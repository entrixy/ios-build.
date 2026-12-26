import Foundation
import Security
import EntrixyCore

/// Device-only receipts, never credentials. Each save rotates a local generation
/// so an old async operation cannot recreate data after RESET or overwrite a
/// receipt written by another view. Read/write failure never creates identity.
@MainActor final class AccessErasureVault:AccessErasureReceiptStorage {
    static let service="com.entrixy.ios.access-erasure-receipts"
    struct Failure:Error {let status:OSStatus}
    private struct Envelope:Codable {let generation:UUID;let receipts:[AccessErasureReceipt]}
    private let serviceName:String
    private var loaded=false
    private var generation:UUID?
    init(service:String="com.entrixy.ios.access-erasure-receipts"){self.serviceName=service}
    private var query:[String:Any] {[kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:serviceName,kSecAttrAccount as String:"receipts"]}
    private func read() throws -> Envelope? {
        var q=query;q[kSecReturnData as String]=true;q[kSecMatchLimit as String]=kSecMatchLimitOne
        var value:CFTypeRef?;let status=SecItemCopyMatching(q as CFDictionary,&value)
        if status==errSecItemNotFound{return nil}
        guard status==errSecSuccess,let data=value as? Data,data.count<=4_194_304 else{throw Failure(status:status)}
        let envelope=try JSONDecoder().decode(Envelope.self,from:data)
        guard envelope.receipts.count<=1000,Set(envelope.receipts.map(\.id)).count==envelope.receipts.count else{throw Failure(status:errSecDecode)}
        for receipt in envelope.receipts{try receipt.validate()};return envelope
    }
    private func write(_ envelope:Envelope) throws {
        let data=try JSONEncoder().encode(envelope)
        guard data.count<=4_194_304 else{throw Failure(status:errSecParam)}
        let attributes:[String:Any]=[kSecValueData as String:data,kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status=SecItemUpdate(query as CFDictionary,attributes as CFDictionary)
        if status==errSecItemNotFound {status=SecItemAdd(query.merging(attributes){_,new in new} as CFDictionary,nil)}
        guard status==errSecSuccess else{throw Failure(status:status)}
    }
    func load() throws -> [AccessErasureReceipt] {
        let envelope=try read();generation=envelope?.generation;loaded=true;return envelope?.receipts ?? []
    }
    func save(_ receipts:[AccessErasureReceipt]) throws {
        guard loaded,try read()?.generation==generation,receipts.count<=1000 else{throw Failure(status:errSecInteractionNotAllowed)}
        for receipt in receipts{try receipt.validate()}
        let next=UUID();try write(Envelope(generation:next,receipts:receipts));generation=next
    }
    static func clearForLocalReset(service:String="com.entrixy.ios.access-erasure-receipts") throws {
        // A tombstone also invalidates a previously empty, already loaded vault.
        try AccessErasureVault(service:service).write(Envelope(generation:UUID(),receipts:[]))
    }
}
