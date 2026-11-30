import Foundation
import Combine
import EntrixyCore

@MainActor final class OwnerRecoveryModel: ObservableObject {
    @Published private(set) var activeServer: String?
    @Published private(set) var messages: [String:String] = [:]
    private unowned let app: AppModel
    private let api: OwnerTransport
    private var generation = UUID()
    init(app: AppModel,api: OwnerTransport) { self.app = app; self.api = api }
    func pause() { generation = UUID() }
    @discardableResult func run(server: String,confirmed: Bool) async -> Bool {
        guard confirmed, activeServer == nil else { return false }
        let app = self.app // Keep the model alive through a suspended request.
        let owner: OwnerAccount
        do { owner = try app.beginOwnerRecoveryOperation(server) }
        catch { return false }
        let token = UUID(); generation = token; activeServer = server
        messages.removeValue(forKey:server)
        defer { activeServer = nil; app.endOwnerRecoveryOperation() }
        do {
            guard let credentials = owner.credentials else { throw OwnerRecoveryExecutor.Failure.invalidResponse }
            _ = try await OwnerRecoveryExecutor.run(owner:owner,fingerprint:app.backupFingerprint(server:server),api:api,
                checkpoint:{ try app.persistOwnerRecoveryStep($0) },shouldContinue:{
                    self.generation == token && app.ownerRecoveryCanContinue(server,credentials:credentials)
                })
            guard let result = try app.owners.first(where:{ $0.server == server }).flatMap({ try OwnerRecoverySummary(owner:$0) }) else {
                throw OwnerRecoveryExecutor.Failure.invalidResponse
            }
            messages[server] = ProductText.string(result.completionMessageKey)
            return true
        } catch {
            let code = (error as? OwnerAPI.Failure)?.code ?? (error as? GuestAPI.Failure)?.code
            if ["wrong_device","evicted","bad_fp"].contains(code ?? "") {
                app.recordOwnerAccessLoss(server)
                messages[server] = ProductText.string("ios_server_ownership_lost")
            } else {
                let key: String
                switch error {
                case OwnerRecoveryExecutor.Failure.stopped: key = "ios_recovery_stopped"
                case OwnerRecoveryExecutor.Failure.unsupported: key = "ios_recovery_unsupported"
                case OwnerRecoveryExecutor.Failure.alreadyKnown: key = "ios_recovery_known"
                case is KeychainStore.Failure: key = "ios_recovery_storage_error"
                default:
                    if code == "network_policy_blocked" { key = "ios_recovery_network_policy" }
                    else if code == "rate_limit" || code == "restore_busy" { key = "ios_recovery_server_busy" }
                    else { key = "ios_recovery_failed" }
                }
                messages[server] = ProductText.string(key)
            }
            return false
        }
    }
}

struct OwnerRecoverySummary {
    struct Row: Identifiable { let id: String; let label: String }
    let restoredObjects: Int
    let restoredKeys: Int
    let manualObjects: [Row]
    let manualKeys: [Row]
    let accountNeedsReview: Bool
    var needsReview: Bool { !manualObjects.isEmpty || !manualKeys.isEmpty || accountNeedsReview }
    var completionMessageKey: String {
        if restoredObjects == 0 && restoredKeys == 0 {
            return needsReview ? "ios_recovery_completed_manual_only" : "ios_recovery_completed_empty"
        }
        return needsReview ? "ios_recovery_completed_review" : "ios_recovery_completed"
    }
    init?(owner: OwnerAccount) throws {
        guard let plan = owner.recoveryArchives?.last else { return nil }
        let source = try plan.sourceOwner()
        restoredObjects = plan.restoredObjects.count; restoredKeys = plan.restoredKeys.count
        let objectIDs = Set(plan.restoredObjects.map(\.id))
        manualObjects = try plan.sourceObjects.filter { !objectIDs.contains($0.id) && $0.pending != .delete }.map {
            Row(id:$0.id.uuidString,label:try $0.metadata(masterKey:source.masterKey)["label"] as? String ?? ProductText.string("ios_obj_own"))
        }
        let restoredUUIDs = Set(plan.restoredKeys.map(\.id))
        let restoredIDs = Set(plan.sourceKeys.filter { restoredUUIDs.contains($0.id) }.compactMap(\.keyID))
        let revokedIDs = Set(plan.sourceKeys.filter { $0.state == .revoked || $0.pending == .keyRevoke }.compactMap(\.keyID))
        var keys: [String:String] = [:]
        for key in plan.sourceKeys where key.state != .revoked && key.pending != .keyRevoke {
            let scope = key.effectiveNumberIDs ?? key.numberIDs
            let needsScopeReview = scope.contains { plan.numberMap[$0] == nil }
            guard !restoredUUIDs.contains(key.id) || needsScopeReview else { continue }
            keys[key.keyID.map(String.init) ?? key.id.uuidString] = key.label
        }
        for key in plan.sourceDelegatedKeys where key.state != .revoked && key.revocationPending != true {
            keys[String(key.keyID)] = keys[String(key.keyID)] ?? key.label
        }
        for key in source.androidKeys ?? [] where !restoredIDs.contains(key.serverKeyID) && !revokedIDs.contains(key.serverKeyID) {
            keys[String(key.serverKeyID)] = keys[String(key.serverKeyID)] ?? key.label
        }
        manualKeys = keys.keys.sorted().map { Row(id:$0,label:keys[$0]!) }
        accountNeedsReview = source.serverSettings?.pendingAccount != nil ||
            (source.serverSettings?.accountEmail != nil && source.serverSettings?.accountEmail != owner.serverSettings?.accountEmail)
    }
}
