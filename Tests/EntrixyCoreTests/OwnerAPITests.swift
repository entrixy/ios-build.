import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import EntrixyCore

private final class OwnerStubProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (Int, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (status, bytes) = try Self.handler!(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: bytes)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

final class OwnerAPITests: XCTestCase {
    func testRecoveryRequiresAnExplicitServerFeatureAndUsesTheAuthenticatedEndpointWithoutRetries() async throws {
        for (payload,expected) in [(#"{"features":{"owner_restore_v1":true}}"#,true),(#"{"features":{"resumable_registration":true}}"#,false)] {
            OwnerStubProtocol.handler = { request in
                XCTAssertEqual(request.httpMethod,"GET"); XCTAssertEqual(request.url?.path,"/api/meta.php")
                return (200,Data(payload.utf8))
            }
            let supported = try await api().supportsOwnerRecovery(server:"owner.invalid")
            XCTAssertEqual(supported,expected)
        }
        let credentials = try OwnerCredentials(deviceID:id,deviceSecret:secret), fingerprint = String(repeating:"c",count:64)
        let data = Data(#"{"step":"object","type":"call","data_cipher":"v1:public-fixture"}"#.utf8)
        var calls = 0
        OwnerStubProtocol.handler = { request in
            calls += 1; XCTAssertEqual(request.url?.absoluteString,"https://owner.invalid/api/owner_restore.php")
            let fields = try self.body(request)
            XCTAssertEqual(Set(fields.keys),["device_id","device_secret","device_fp","step","type","data_cipher"])
            XCTAssertEqual(fields["device_id"] as? String,self.id)
            XCTAssertEqual(fields["device_secret"] as? String,self.secret)
            XCTAssertEqual(fields["device_fp"] as? String,fingerprint)
            throw URLError(.networkConnectionLost)
        }
        do { _ = try await api().restoreOwnerStep(server:"owner.invalid",credentials:credentials,fingerprint:fingerprint,body:data); XCTFail("Lost reply was hidden") }
        catch { XCTAssertEqual((error as? URLError)?.code,.networkConnectionLost) }
        XCTAssertEqual(calls,1,"Only explicit checkpoint resume may send recovery again")
        let override = Data(#"{"step":"object","device_secret":"another-owner"}"#.utf8)
        do { _ = try await api().restoreOwnerStep(server:"owner.invalid",credentials:credentials,fingerprint:fingerprint,body:override); XCTFail("Payload replaced owner authentication") }
        catch { }
        XCTAssertEqual(calls,1)
    }
    func testResumableRegistrationSendsOnlyReservedWireCredentialsAndRejectsAnotherIdentity() async throws {
        let reservation = try OwnerCredentials(deviceID:String(repeating:"c",count:32),deviceSecret:String(repeating:"d",count:64))
        OwnerStubProtocol.handler = { request in
            let fields = try self.body(request)
            XCTAssertEqual(fields as? [String:String],["registration_id":reservation.deviceID,"registration_secret":reservation.deviceSecret])
            return (200,try JSONSerialization.data(withJSONObject:["device_id":reservation.deviceID,"device_secret":reservation.deviceSecret]))
        }
        let received = try await api().register(server:"owner.invalid",accessCode:"",accountToken:nil,reservation:reservation)
        XCTAssertEqual(received,reservation)
        OwnerStubProtocol.handler = { _ in
            (200,try JSONSerialization.data(withJSONObject:["device_id":self.id,"device_secret":self.secret]))
        }
        do { _ = try await api().register(server:"owner.invalid",accessCode:"",accountToken:nil,reservation:reservation); XCTFail("Server substituted another registration") }
        catch { XCTAssertEqual((error as? OwnerAPI.Failure)?.code,"registration_conflict") }
    }
    func testReservationProbeNeverCallsLegacyRegistrationAndStrictlyChecksReadOnlyReplies() async throws {
        let credentials = try OwnerCredentials(deviceID:id,deviceSecret:secret)
        for metadata in [#"{"features":{"resumable_registration":true}}"#,#"{"features":{"registration_probe_v1":false}}"#] {
            var calls = 0
            OwnerStubProtocol.handler = { request in
                calls += 1; XCTAssertEqual(request.httpMethod,"GET")
                XCTAssertEqual(request.url?.path,"/api/meta.php")
                return (200,Data(metadata.utf8))
            }
            let absent = try await api().registrationReservationIsAbsent(server:"owner.invalid",credentials:credentials)
            XCTAssertFalse(absent); XCTAssertEqual(calls,1,"Old endpoints must never receive an ignored dry_run")
        }
        for state in ["absent","known"] {
            var posts = 0
            OwnerStubProtocol.handler = { request in
                if request.httpMethod == "GET" { return (200,Data(#"{"features":{"registration_probe_v1":true}}"#.utf8)) }
                posts += 1
                XCTAssertEqual(request.url?.path,"/api/register_host.php")
                let fields = try self.body(request)
                XCTAssertEqual(Set(fields.keys),["registration_id","registration_secret","dry_run"])
                XCTAssertEqual(fields["registration_id"] as? String,self.id)
                XCTAssertEqual(fields["registration_secret"] as? String,self.secret)
                XCTAssertEqual(fields["dry_run"] as? Int,1)
                return (200,try JSONSerialization.data(withJSONObject:["ok":1,"dry_run":1,"registration":state]))
            }
            let absent = try await api().registrationReservationIsAbsent(server:"owner.invalid",credentials:credentials)
            XCTAssertEqual(absent,state == "absent"); XCTAssertEqual(posts,1)
        }
        for (status,payload) in [(409,#"{"error":"registration_conflict"}"#),(200,#"{"ok":1,"registration":"absent"}"#),(200,#"{"ok":1,"dry_run":1,"registration":"unexpected"}"#)] {
            OwnerStubProtocol.handler = { request in
                if request.httpMethod == "GET" { return (200,Data(#"{"features":{"registration_probe_v1":true}}"#.utf8)) }
                return (status,Data(payload.utf8))
            }
            do { _ = try await api().registrationReservationIsAbsent(server:"owner.invalid",credentials:credentials); XCTFail("Invalid probe became permission to import") }
            catch { if status == 409 { XCTAssertEqual((error as? OwnerAPI.Failure)?.code,"registration_conflict") } }
        }
    }
    private let id = String(repeating: "a", count: 32)
    private let secret = String(repeating: "b", count: 64)
    override func tearDown() { OwnerStubProtocol.handler = nil; super.tearDown() }
    private func api() -> OwnerAPI {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [OwnerStubProtocol.self]
        return OwnerAPI(configuration: config)
    }
    private func body(_ request: URLRequest) throws -> [String: Any] {
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 1024)
            while true {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n == 0 { break }
                guard n > 0 else { throw URLError(.cannotParseResponse) }
                data.append(contentsOf: buffer.prefix(n))
            }
        }
        return try JSONSerialization.jsonObject(with: data) as! [String: Any]
    }
    func testOptionalAccountUsesAndroidEndpointsWithoutSendingOwnerKeysOrFollowingAnotherHost() async throws {
        OwnerStubProtocol.handler = { request in
            XCTAssertEqual(request.url?.host,"owner.invalid")
            let fields = try self.body(request)
            switch request.url!.lastPathComponent {
            case "pwa_login.php":
                XCTAssertEqual(fields as? [String:String],["email":"me@example.test","password":"public-test-password"])
                return (200,Data(#"{"token":"public-test-account-token"}"#.utf8))
            case "register_host.php":
                XCTAssertEqual(fields as? [String:String],["access_code":"public-code","account_token":"public-test-account-token"])
                return (200,try JSONSerialization.data(withJSONObject:["device_id":self.id,"device_secret":self.secret,"account":true]))
            default:
                XCTAssertEqual(request.url?.path,"/api/host_account.php")
                XCTAssertEqual(fields as? [String:String],["device_id":self.id,"device_secret":self.secret,"account_token":""])
                return (200,Data(#"{"ok":1,"account":null}"#.utf8))
            }
        }
        let client = api()
        let token = try await client.accountLogin(server:"owner.invalid",email:"me@example.test",password:"public-test-password")
        let credentials = try await client.register(server:"owner.invalid",accessCode:"public-code",accountToken:token)
        let account = try await client.linkAccount(server:"owner.invalid",credentials:credentials,token:nil)
        XCTAssertNil(account)
    }
    func testOwnerSuiteNegotiationRejectsAnExplicitMismatchAndKeepsLegacyFallback() async throws {
        for (json,expected) in [(#"{"protocol":{"suites":["v2","v1"]}}"#,true),(#"{"protocol":{"suites":["v2"]}}"#,false)] {
            OwnerStubProtocol.handler = { request in XCTAssertEqual(request.httpMethod,"GET"); XCTAssertEqual(request.url?.path,"/api/meta.php"); return (200,Data(json.utf8)) }
            let supported = try await api().supportsOwnerSuite(server:"owner.invalid")
            XCTAssertEqual(supported,expected)
        }
        OwnerStubProtocol.handler = { _ in throw URLError(.cannotConnectToHost) }
        let legacy = try await api().supportsOwnerSuite(server:"owner.invalid"); XCTAssertTrue(legacy)
    }

    func testRegistrationMatchesAndroidAndOmitsLocalSecrets() async throws {
        OwnerStubProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://owner.invalid/api/register_host.php")
            XCTAssertEqual(request.httpMethod, "POST")
            let body = try self.body(request)
            XCTAssertEqual(body as? [String: String], ["access_code": "test-code"])
            return (200, try JSONSerialization.data(withJSONObject: ["device_id": self.id, "device_secret": self.secret]))
        }
        let credentials = try await api().register(server: "OWNER.invalid", accessCode: "test-code")
        XCTAssertEqual(credentials.deviceID, id)
        XCTAssertEqual(credentials.deviceSecret, secret)
    }

    func testLostRegistrationResponseIsNotRetried() async throws {
        var calls = 0
        OwnerStubProtocol.handler = { _ in calls += 1; throw URLError(.networkConnectionLost) }
        do { _ = try await api().register(server: "owner.invalid"); XCTFail("Must report uncertain registration") }
        catch {}
        XCTAssertEqual(calls, 1)
    }

    func testRedirectAndInvalidCredentialsAreRejected() async throws {
        for (status, data) in [(302, Data("{}".utf8)), (200, Data(#"{"device_id":"wrong","device_secret":"wrong"}"#.utf8))] {
            OwnerStubProtocol.handler = { _ in (status, data) }
            do { _ = try await api().register(server: "owner.invalid"); XCTFail("Invalid response accepted") }
            catch {}
        }
    }

    func testSyncSendsOwnerCredentialsAndFingerprintOnly() async throws {
        let fingerprint = String(repeating: "c", count: 64)
        OwnerStubProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/host_sync.php")
            XCTAssertEqual(try self.body(request) as? [String: String], ["device_id": self.id, "device_secret": self.secret, "device_fp": fingerprint])
            return (200, Data(#"{"numbers":[{"id":1,"type":"device"}],"keys":[{"id":2}]}"#.utf8))
        }
        let data = try await api().sync(server: "owner.invalid", credentials: OwnerCredentials(deviceID: id, deviceSecret: secret), fingerprint: fingerprint)
        XCTAssertEqual(try OwnerSnapshot.decode(data).objectCount, 1)
        XCTAssertEqual(try OwnerSnapshot.decode(data).guestKeyCount, 1)
    }

    func testInvalidSnapshotsCannotBecomeEmptySuccessfulSync() throws {
        for json in [#"{}"#, #"{"numbers":[],"keys":null}"#,
                     #"{"numbers":[{"id":true,"type":"device"}],"keys":[]}"#,
                     #"{"numbers":[{"id":1,"type":"unknown"}],"keys":[]}"#,
                     #"{"numbers":[],"keys":[{"id":1},{"id":1}]}"#] {
            XCTAssertThrowsError(try OwnerSnapshot.decode(Data(json.utf8)), json)
        }
    }

    func testPendingAccountRetainsMasterKeyAcrossSerialization() throws {
        let first = try OwnerAccount(server: "https://OWNER.invalid/")
        let second = try JSONDecoder().decode(OwnerAccount.self, from: JSONEncoder().encode(first))
        XCTAssertEqual(first, second)
        XCTAssertTrue(second.registrationPending)
        XCTAssertEqual(second.masterKey.count, 32)
        try second.validate()
    }
    func testObjectMutationAuthenticatesWithoutLeakingWrappedKeys() async throws {
        let owner = try OwnerAccount(server: "owner.invalid")
        let object = try OwnerObject(masterKey: owner.masterKey, label: "Ворота", kind: "call", phone: "+79990000000")
        OwnerStubProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/number_add.php")
            let body = try self.body(request)
            XCTAssertEqual(body["device_id"] as? String, self.id)
            XCTAssertEqual(body["device_secret"] as? String, self.secret)
            XCTAssertEqual(body["device_fp"] as? String, String(repeating: "c", count: 64))
            XCTAssertEqual(body["data_cipher"] as? String, object.cipher)
            XCTAssertNil(body["wrappedKey"])
            XCTAssertNil(body["masterKey"])
            XCTAssertNil(body["phone"])
            XCTAssertNil(body["label"])
            return (200, Data(#"{"id":7}"#.utf8))
        }
        _ = try await api().mutate(server: "owner.invalid", credentials: OwnerCredentials(deviceID: id, deviceSecret: secret), fingerprint: String(repeating: "c", count: 64), operation: .create, body: object.request())
    }

    func testMutationCannotOverrideInstallationAuthentication() async throws {
        var requests = 0
        OwnerStubProtocol.handler = { _ in requests += 1; return (200, Data("{}".utf8)) }
        do {
            _ = try await api().mutate(server: "owner.invalid", credentials: OwnerCredentials(deviceID: id, deviceSecret: secret), fingerprint: String(repeating: "c", count: 64), operation: .create, body: Data(#"{"device_id":"other"}"#.utf8))
            XCTFail("Protected authentication field accepted")
        } catch {}
        XCTAssertEqual(requests, 0)
    }

}
