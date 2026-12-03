import Foundation
import Security

struct PushReceipt: Codable, Equatable {
    let origin: URL
    let userID: Int
    let token: String
    let secret: String
}

protocol PushVaultStore {
    func read() throws -> [PushReceipt]
    func write(_ records: [PushReceipt]) throws
}

/// Missing item is the only empty state. Decode/locked-keychain errors never reset it.
final class PushVault: PushVaultStore {
    private let service: String
    init(service: String = "ru.tyotya.ios.push-revocations") { self.service = service }
    private var query: [String: Any] { [kSecClass as String:kSecClassGenericPassword,
        kSecAttrService as String:service, kSecAttrAccount as String:"receipts"] }
    func read() throws -> [PushReceipt] {
        var q = query; q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let data = result as? Data else { throw NSError(domain:"PushVault",code:Int(status)) }
        return try JSONDecoder().decode([PushReceipt].self, from:data)
    }
    func write(_ records: [PushReceipt]) throws {
        let data = try JSONEncoder().encode(records)
        let attrs: [String:Any] = [kSecValueData as String:data,
            kSecAttrAccessible as String:kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(query.merging(attrs){_,new in new} as CFDictionary,nil) }
        guard status == errSecSuccess else { throw NSError(domain:"PushVault",code:Int(status)) }
    }
    static func secret() throws -> String {
        var bytes = [UInt8](repeating:0,count:32)
        let status = SecRandomCopyBytes(kSecRandomDefault,bytes.count,&bytes)
        guard status == errSecSuccess else { throw NSError(domain:"PushVault",code:Int(status)) }
        return bytes.map { String(format:"%02x",$0) }.joined()
    }
}

/// Persist revocation capability BEFORE bind; lost responses remain safely revocable.
final class PushBinding {
    private let transport: GeoSession
    private let vault: PushVaultStore
    private var active: PushReceipt?
    private var wanted: (Int, URL, String)?
    private var busy = false
    var isBound: Bool { active != nil }
    init(transport: GeoSession, vault: PushVaultStore = PushVault()) { self.transport=transport; self.vault=vault }

    func authenticate(userID: Int, origin: URL, token: String) {
        guard OriginPolicy.trusted(origin), userID > 0 else { return }
        if let current=active, current.userID==userID, current.origin.host==origin.host, current.token==token { return }
        wanted=(userID,origin,token); process()
    }
    func logout() { wanted=nil; active=nil; transport.clear(); busy=false; process() }

    private func process() {
        guard !busy else { return }
        do {
            let records=try vault.read()
            if let record=records.first {
                busy=true
                transport.perform(origin:record.origin,path:"/ajax/ios_push.php",
                    payload:["action":"revoke","token":record.token,"revocation_secret":record.secret],anonymousRevocation:true) { [weak self] result in
                    guard let self=self else { return }; self.busy=false
                    if case .success = result {
                        do { try self.vault.write(try self.vault.read().filter{$0 != record}); self.process() } catch { return }
                    }
                }
                return
            }
            guard let (uid,origin,token)=wanted else { return }
            let record=PushReceipt(origin:origin,userID:uid,token:token,secret:try PushVault.secret())
            try vault.write([record]); busy=true
            transport.perform(origin:origin,path:"/ajax/ios_push.php",
                payload:["action":"prepare","token":token,"revocation_secret":record.secret],expectedUser:uid) { [weak self] result in
                guard let self=self else { return }
                guard case .success = result, self.wanted?.0==uid, self.wanted?.2==token else { self.busy=false; return }
                self.transport.perform(origin:origin,path:"/ajax/ios_push.php",
                    payload:["action":"bind","token":token,"revocation_secret":record.secret,"app_version":"1.1.44"],expectedUser:uid) { [weak self] result in
                    guard let self=self else { return }; self.busy=false
                    if case .success = result, self.wanted?.0==uid,self.wanted?.2==token { self.active=record }
                    // Persisted receipt survives a lost response and is revoked before rebinding.
                }
            }
        } catch { return } // Fail closed on Keychain failure; never silently discard a receipt.
    }
}
