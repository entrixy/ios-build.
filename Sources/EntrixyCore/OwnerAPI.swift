import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public protocol OwnerTransport {
    func registrationReservationIsAbsent(server: String, credentials: OwnerCredentials) async throws -> Bool
    func supportsOwnerRecovery(server: String) async throws -> Bool
    func restoreOwnerStep(server: String, credentials: OwnerCredentials, fingerprint: String, body: Data) async throws -> Data
    func supportsResumableRegistration(server: String) async throws -> Bool
    func register(server: String, accessCode: String, accountToken: String?, reservation: OwnerCredentials) async throws -> OwnerCredentials
    func dataDeletion(server: String, credentials: OwnerCredentials?, receipt: DataDeletionReceipt, accountToken: String?, submit: Bool) async throws -> DataDeletionResult
    func supportsOwnerSuite(server: String) async throws -> Bool
    func accountLogin(server: String, email: String, password: String) async throws -> String
    func linkAccount(server: String, credentials: OwnerCredentials, token: String?) async throws -> String?
    func register(server: String, accessCode: String, accountToken: String?) async throws -> OwnerCredentials
    func companyInvite(server: String, code: String) async throws -> KnownCompany
    func companyClaim(server: String, credentials: OwnerCredentials, code: String) async throws
    func live(server: String, credentials: OwnerCredentials, fingerprint: String) throws -> OwnerLiveTransport
    func register(server: String, accessCode: String) async throws -> OwnerCredentials
    func sync(server: String, credentials: OwnerCredentials, fingerprint: String) async throws -> Data
    func mutate(server: String, credentials: OwnerCredentials, fingerprint: String, operation: OwnerOperation, body: Data) async throws -> Data
}

public extension OwnerTransport {
    func registrationReservationIsAbsent(server: String, credentials: OwnerCredentials) async throws -> Bool { false }
    func supportsOwnerRecovery(server: String) async throws -> Bool { false }
    func restoreOwnerStep(server: String, credentials: OwnerCredentials, fingerprint: String, body: Data) async throws -> Data { throw GuestCrypto.Failure.invalidEnvelope }
    func supportsResumableRegistration(server: String) async throws -> Bool { false }
    func register(server: String, accessCode: String, accountToken: String?, reservation: OwnerCredentials) async throws -> OwnerCredentials {
        throw GuestCrypto.Failure.invalidEnvelope
    }
    func dataDeletion(server: String, credentials: OwnerCredentials?, receipt: DataDeletionReceipt, accountToken: String?, submit: Bool) async throws -> DataDeletionResult { throw GuestCrypto.Failure.invalidEnvelope }
    func supportsOwnerSuite(server: String) async throws -> Bool { true }
    func accountLogin(server: String, email: String, password: String) async throws -> String { throw GuestCrypto.Failure.invalidEnvelope }
    func linkAccount(server: String, credentials: OwnerCredentials, token: String?) async throws -> String? { throw GuestCrypto.Failure.invalidEnvelope }
    func register(server: String, accessCode: String, accountToken: String?) async throws -> OwnerCredentials {
        guard accountToken == nil else { throw GuestCrypto.Failure.invalidEnvelope }
        return try await register(server:server,accessCode:accessCode)
    }
    func companyInvite(server: String, code: String) async throws -> KnownCompany { throw GuestCrypto.Failure.invalidEnvelope }
    func companyClaim(server: String, credentials: OwnerCredentials, code: String) async throws { throw GuestCrypto.Failure.invalidEnvelope }
    func live(server: String, credentials: OwnerCredentials, fingerprint: String) throws -> OwnerLiveTransport { throw GuestCrypto.Failure.invalidEnvelope }
    func mutate(server: String, credentials: OwnerCredentials, fingerprint: String, operation: OwnerOperation, body: Data) async throws -> Data {
        throw GuestCrypto.Failure.invalidEnvelope
    }
}

/// Mirrors Android Api.registerHost/hostSync, without credential redirects or retries.
public final class OwnerAPI: OwnerTransport {
    public struct Failure: Error {
        public let status: Int
        public let code: String
    }
    private let sessions: ServerHTTPSession
    public convenience init() { self.init(configuration: .ephemeral) }
    init(configuration: URLSessionConfiguration) {
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        sessions = ServerHTTPSession(configuration:configuration)
    }
    public func live(server: String, credentials: OwnerCredentials, fingerprint: String) throws -> OwnerLiveTransport {
        try credentials.validate()
        guard fingerprint.count == 64, fingerprint.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              let url = URL(string: "wss://\(try GuestInvite.normalizeServer(server))/ws") else { throw GuestCrypto.Failure.invalidEnvelope }
        return OwnerLiveSession(socket:try sessions.session(for:url).webSocketTask(with:url),credentials:credentials,fingerprint:fingerprint)
    }

    public func register(server: String, accessCode: String = "") async throws -> OwnerCredentials {
        try await register(server:server,accessCode:accessCode,accountToken:nil)
    }
    public func register(server: String, accessCode: String, accountToken: String?) async throws -> OwnerCredentials {
        try await registerRequest(server:server,accessCode:accessCode,accountToken:accountToken,reservation:nil)
    }
    public func register(server: String, accessCode: String, accountToken: String?, reservation: OwnerCredentials) async throws -> OwnerCredentials {
        try reservation.validate()
        return try await registerRequest(server:server,accessCode:accessCode,accountToken:accountToken,reservation:reservation)
    }
    private func registerRequest(server: String, accessCode: String, accountToken: String?, reservation: OwnerCredentials?) async throws -> OwnerCredentials {
        guard accessCode.utf8.count <= 8192, (accountToken?.utf8.count ?? 0) <= 32768 else { throw GuestCrypto.Failure.invalidEnvelope }
        var fields = accessCode.isEmpty ? [:] : ["access_code": accessCode]
        if let accountToken { guard !accountToken.isEmpty else { throw GuestCrypto.Failure.invalidEnvelope }; fields["account_token"] = accountToken }
        if let reservation {
            fields["registration_id"] = reservation.deviceID
            fields["registration_secret"] = reservation.deviceSecret
        }
        let data = try await post(server: server, endpoint: "register_host", body: fields)
        guard let body = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = body["device_id"] as? String, let secret = body["device_secret"] as? String else {
            throw Failure(status: 200, code: "invalid_registration")
        }
        let credentials = try OwnerCredentials(deviceID:id,deviceSecret:secret)
        guard reservation == nil || reservation == credentials else { throw Failure(status:200,code:"registration_conflict") }
        return credentials
    }

    /// Never send dry_run to an older register endpoint: it could ignore it and create a host.
    public func registrationReservationIsAbsent(server: String, credentials: OwnerCredentials) async throws -> Bool {
        try credentials.validate()
        let host = try GuestInvite.normalizeServer(server)
        guard let url = URL(string:"https://\(host)/api/meta.php") else { throw GuestCrypto.Failure.invalidEnvelope }
        let (data,response) = try await sessions.session(for:url).data(from:url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, data.count <= 4_194_304,
              let json = try JSONSerialization.jsonObject(with:data) as? [String:Any],
              let features = json["features"] as? [String:Any],
              (features["registration_probe_v1"] as? NSNumber)?.boolValue == true else { return false }
        let reply = try await post(server:server,endpoint:"register_host",body:[
            "registration_id":credentials.deviceID,"registration_secret":credentials.deviceSecret,"dry_run":1])
        guard let value = try JSONSerialization.jsonObject(with:reply) as? [String:Any],
              (value["ok"] as? NSNumber)?.intValue == 1, (value["dry_run"] as? NSNumber)?.intValue == 1,
              let state = value["registration"] as? String, ["absent","known"].contains(state) else {
            throw GuestCrypto.Failure.invalidEnvelope
        }
        return state == "absent"
    }

    public func supportsOwnerRecovery(server: String) async throws -> Bool {
        let host = try GuestInvite.normalizeServer(server)
        guard let url = URL(string:"https://\(host)/api/meta.php") else { throw GuestCrypto.Failure.invalidEnvelope }
        let (data,response) = try await sessions.session(for:url).data(from:url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, data.count <= 4_194_304,
              let json = try JSONSerialization.jsonObject(with:data) as? [String:Any],
              let features = json["features"] as? [String:Any] else { return false }
        return (features["owner_restore_v1"] as? NSNumber)?.boolValue == true
    }
    public func supportsResumableRegistration(server: String) async throws -> Bool {
        let host = try GuestInvite.normalizeServer(server)
        guard let url = URL(string:"https://\(host)/api/meta.php") else { throw GuestCrypto.Failure.invalidEnvelope }
        let (data,response) = try await sessions.session(for:url).data(from:url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, data.count <= 4_194_304,
              let json = try JSONSerialization.jsonObject(with:data) as? [String:Any],
              let features = json["features"] as? [String:Any] else { return false }
        return (features["resumable_registration"] as? NSNumber)?.boolValue == true
    }

    public func supportsOwnerSuite(server: String) async throws -> Bool {
        let host = try GuestInvite.normalizeServer(server)
        guard let url = URL(string:"https://\(host)/api/meta.php") else { throw GuestCrypto.Failure.invalidEnvelope }
        do {
            let session = try sessions.session(for:url)
            let (data,_) = try await session.data(from:url)
            guard data.count <= 4_194_304, let json = try JSONSerialization.jsonObject(with:data) as? [String:Any] else { throw GuestCrypto.Failure.invalidEnvelope }
            let protocolInfo = json["protocol"] as? [String:Any]
            let suites = protocolInfo?["suites"] as? [String] ?? []
            return suites.contains("v1")
        } catch {
            // Api.agreedSuite keeps the original v1 fallback for old/unavailable
            // metadata. Actual signed requests still have to pass server auth.
            return true
        }
    }
    public func accountLogin(server: String, email: String, password: String) async throws -> String {
        guard !email.isEmpty, email.utf8.count <= 512, !password.isEmpty, password.utf8.count <= 4096 else { throw GuestCrypto.Failure.invalidEnvelope }
        let data = try await post(server:server,endpoint:"pwa_login",body:["email":email,"password":password])
        guard let json = try JSONSerialization.jsonObject(with:data) as? [String:Any],
              let token = json["token"] as? String, !token.isEmpty, token.utf8.count <= 32768 else { throw GuestCrypto.Failure.invalidEnvelope }
        return token
    }
    public func linkAccount(server: String, credentials: OwnerCredentials, token: String?) async throws -> String? {
        try credentials.validate()
        guard (token?.utf8.count ?? 0) <= 32768 else { throw GuestCrypto.Failure.invalidEnvelope }
        let data = try await post(server:server,endpoint:"host_account",body:["device_id":credentials.deviceID,"device_secret":credentials.deviceSecret,"account_token":token ?? ""])
        guard let json = try JSONSerialization.jsonObject(with:data) as? [String:Any],
              (json["ok"] as? NSNumber)?.boolValue == true, let account = json["account"] else { throw GuestCrypto.Failure.invalidEnvelope }
        if account is NSNull { return nil }
        guard let email = account as? String, !email.isEmpty, email.utf8.count <= 512,
              !email.contains("\r"), !email.contains("\n") else { throw GuestCrypto.Failure.invalidEnvelope }
        return email
    }

    public func sync(server: String, credentials: OwnerCredentials, fingerprint: String) async throws -> Data {
        try credentials.validate()
        guard fingerprint.utf8.count == 64, fingerprint.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw Failure(status: 0, code: "invalid_fingerprint")
        }
        let data = try await post(server: server, endpoint: "host_sync", body: [
            "device_id": credentials.deviceID, "device_secret": credentials.deviceSecret, "device_fp": fingerprint
        ])
        _ = try OwnerSnapshot.decode(data)
        return data
    }

    public func restoreOwnerStep(server: String, credentials: OwnerCredentials, fingerprint: String, body: Data) async throws -> Data {
        try await authenticatedPost(server:server,credentials:credentials,fingerprint:fingerprint,endpoint:"owner_restore",body:body)
    }
    public func mutate(server: String, credentials: OwnerCredentials, fingerprint: String, operation: OwnerOperation, body: Data) async throws -> Data {
        try await authenticatedPost(server:server,credentials:credentials,fingerprint:fingerprint,endpoint:operation.rawValue,body:body)
    }
    private func authenticatedPost(server: String, credentials: OwnerCredentials, fingerprint: String, endpoint: String, body: Data) async throws -> Data {
        try credentials.validate()
        guard fingerprint.utf8.count == 64, fingerprint.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              var fields = try JSONSerialization.jsonObject(with: body) as? [String: Any],
              fields["device_id"] == nil, fields["device_secret"] == nil, fields["device_fp"] == nil else {
            throw GuestCrypto.Failure.invalidEnvelope
        }
        fields["device_id"] = credentials.deviceID
        fields["device_secret"] = credentials.deviceSecret
        fields["device_fp"] = fingerprint
        return try await post(server: server, endpoint: endpoint, body: fields)
    }

    public func companyInvite(server: String, code: String) async throws -> KnownCompany {
        guard CompanyInvite.validCode(code) else { throw GuestCrypto.Failure.invalidEnvelope }
        let data = try await post(server:server,endpoint:"company",body:["code":code],query:"a=invite")
        guard let json = try JSONSerialization.jsonObject(with:data) as? [String:Any] else { throw GuestCrypto.Failure.invalidEnvelope }
        return try KnownCompany(server:server,json:json,pendingCode:code)
    }
    public func companyClaim(server: String, credentials: OwnerCredentials, code: String) async throws {
        try credentials.validate()
        guard CompanyInvite.validCode(code) else { throw GuestCrypto.Failure.invalidEnvelope }
        _ = try await post(server:server,endpoint:"company",body:["code":code,"device_id":credentials.deviceID,"device_secret":credentials.deviceSecret],query:"a=claim")
    }
    public func dataDeletion(server: String, credentials: OwnerCredentials?, receipt: DataDeletionReceipt, accountToken: String? = nil, submit: Bool) async throws -> DataDeletionResult {
        try receipt.validate()
        var body: [String: Any] = ["operation": submit ? "request" : "status", "request_id": receipt.id, "receipt": receipt.token]
        if submit {
            guard let credentials else { throw GuestCrypto.Failure.invalidEnvelope }; try credentials.validate()
            body["device_id"] = credentials.deviceID; body["device_secret"] = credentials.deviceSecret
            body["scope"] = receipt.scope.rawValue; body["confirmation"] = "DELETE"
            if let accountToken { guard !accountToken.isEmpty, accountToken.utf8.count <= 32768 else { throw GuestCrypto.Failure.invalidEnvelope }; body["account_token"] = accountToken }
        }
        let data = try await post(server: server, endpoint: "data_deletion", body: body)
        let result = try JSONDecoder().decode(DataDeletionResult.self, from: data); try result.validate()
        guard result.requestID == receipt.id, result.scope == receipt.scope else { throw GuestCrypto.Failure.invalidEnvelope }
        return result
    }
    public func accessErasure(server:String,credentials:OwnerCredentials?,fingerprint:String?,body:[String:Any]) async throws -> Data {
        var fields=body
        if let credentials {
            try credentials.validate()
            guard let fingerprint,fingerprint.count==64,fingerprint.utf8.allSatisfy({(48...57).contains($0)||(97...102).contains($0)}) else {throw GuestCrypto.Failure.invalidEnvelope}
            fields["device_id"]=credentials.deviceID;fields["device_secret"]=credentials.deviceSecret;fields["device_fp"]=fingerprint
        }
        return try await post(server:server,endpoint:"access_erasure",body:fields)
    }
    private func post(server: String, endpoint: String, body: [String: Any], query: String? = nil) async throws -> Data {
        let host = try GuestInvite.normalizeServer(server)
        guard let url = URL(string: "https://\(host)/api/\(endpoint).php" + (query.map { "?" + $0 } ?? "")) else { throw Failure(status: 0, code: "invalid_server") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: .sortedKeys)
        let session = try sessions.session(for:url)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure(status: 0, code: "invalid_response") }
        guard data.count <= 4_194_304 else { throw Failure(status: http.statusCode, code: "response_too_large") }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure(status: http.statusCode, code: "invalid_response")
        }
        if let code = json["error"] as? String { throw Failure(status: http.statusCode, code: code) }
        guard (200..<300).contains(http.statusCode) else { throw Failure(status: http.statusCode, code: "invalid_response") }
        return data
    }
}
