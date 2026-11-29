import Foundation

/// Coordinates only registry recovery. Every mutation is explicitly initiated
/// by the caller and protected by a durable checkpoint; no call/radio/action API.
@MainActor public enum OwnerRecoveryExecutor {
    public enum Failure: Error { case unsupported, alreadyKnown, stopped, invalidResponse }
    public static func run(owner original: OwnerAccount, fingerprint: String, api: OwnerTransport,
                           checkpoint: (OwnerAccount) throws -> Void,
                           shouldContinue: () -> Bool = { true }) async throws -> OwnerAccount {
        func active() throws { guard !Task.isCancelled, shouldContinue() else { throw Failure.stopped } }
        try active(); try original.validate()
        guard let credentials = original.credentials, original.ownershipLost != true,
              fingerprint.utf8.count == 64,
              fingerprint.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              original.serverSettings?.deletionReceipt == nil else { throw Failure.unsupported }
        var owner = original
        var needsRegistration = false
        do {
            _ = try OwnerSnapshot.decode(await api.sync(server:owner.server,credentials:credentials,fingerprint:fingerprint))
            try active()
            if owner.recoveryPlan == nil { throw Failure.alreadyKnown }
        } catch let error as OwnerAPI.Failure {
            guard error.status == 401 && error.code == "auth" else { throw error }
            try active(); needsRegistration = true
        }
        let supported = try await api.supportsOwnerRecovery(server:owner.server); try active()
        let resumable = try await api.supportsResumableRegistration(server:owner.server); try active()
        guard supported && resumable else { throw Failure.unsupported }
        var plan: OwnerRecoveryPlan
        if let saved = owner.recoveryPlan { try saved.validate(owner:owner); plan = saved }
        else {
            plan = try OwnerRecoveryPlan(owner:owner)
            owner.recoveryPlan = plan
            try checkpoint(owner) // Entire original owner is durable before registration.
        }
        if needsRegistration {
            try active()
            let received = try await api.register(server:owner.server,accessCode:owner.serverSettings?.accessCode ?? "",accountToken:nil,reservation:credentials)
            try active()
            guard received == credentials else { throw Failure.invalidResponse }
        }
        for object in plan.recoverableObjects where !plan.restoredObjects.contains(where:{ $0.id == object.id }) {
            try active()
            let data = try await api.restoreOwnerStep(server:owner.server,credentials:credentials,fingerprint:fingerprint,
                body:plan.objectRequest(object.id,owner:owner))
            try active()
            guard let reply = try JSONSerialization.jsonObject(with:data) as? [String:Any] else { throw Failure.invalidResponse }
            try plan.recordObject(object.id,numberID:OwnerObject.replyID(reply["id"]),owner:owner)
            owner.recoveryPlan = plan; try checkpoint(owner)
        }
        for key in plan.sourceKeys where !plan.restoredKeys.contains(where:{ $0.id == key.id }) {
            let mappedScope = (key.effectiveNumberIDs ?? key.numberIDs).filter { plan.numberMap[$0] != nil }
            guard key.company == nil, key.pending == nil, key.accessNeedsReview != true,
                  [.active,.paused].contains(key.state), !mappedScope.isEmpty,
                  mappedScope.allSatisfy({ key.grantedAccess?[String($0)] != nil }) else { continue }
            try active()
            if !plan.preparedKeys.contains(where:{ $0.id == key.id }) {
                _ = try plan.prepareKey(key.id,owner:owner)
                owner.recoveryPlan = plan; try checkpoint(owner) // Randomized cipher fixed before sending.
            }
            try active()
            let data = try await api.restoreOwnerStep(server:owner.server,credentials:credentials,fingerprint:fingerprint,
                body:plan.keyRequest(key.id,owner:owner))
            try active()
            guard let reply = try JSONSerialization.jsonObject(with:data) as? [String:Any] else { throw Failure.invalidResponse }
            try plan.recordKey(key.id,keyID:OwnerObject.replyID(reply["id"]),owner:owner)
            owner.recoveryPlan = plan; try checkpoint(owner)
        }
        try active()
        let snapshot = try OwnerSnapshot.decode(await api.sync(server:owner.server,credentials:credentials,fingerprint:fingerprint))
        try active()
        var adopted = owner
        adopted.objects = plan.restoredObjects; adopted.issuedKeys = plan.restoredKeys
        // Old server-number references are retained in the complete source
        // archive, never left pointing at unrelated newly allocated rows.
        adopted.delegatedKeys = []; adopted.androidKeys = nil; adopted.androidKeyFailures = nil
        let restoredKeyIDs = Set(plan.restoredKeys.map { $0.id.uuidString })
        adopted.bundleRefreshQueue = owner.bundleRefreshQueue?.filter { restoredKeyIDs.contains($0.key) }
        adopted.bleRestoreObjectIDs = nil; adopted.bleRestorePending = nil
        var reserved = Set(owner.reservedGuestIDs ?? [])
        reserved.formUnion(plan.sourceKeys.map(\.guestID)); reserved.formUnion(plan.sourceDelegatedKeys.map(\.guestID))
        reserved.formUnion((owner.androidKeys ?? []).compactMap(\.guestID))
        adopted.reservedGuestIDs = reserved.sorted()
        adopted.recoveryPlan = nil
        adopted.recoveryArchives = (owner.recoveryArchives ?? []) + [plan]
        try adopted.reconcileObjects(snapshot); try adopted.reconcileIssuedKeys(snapshot); try adopted.reconcileAccount(snapshot)
        for object in plan.restoredObjects {
            guard let current = adopted.objects?.first(where:{ $0.id == object.id }), current.available == true,
                  current.numberID == object.numberID, current.cipher == object.cipher else { throw Failure.invalidResponse }
        }
        for key in plan.restoredKeys {
            let mode = try plan.initialMode(for:key.id)
            guard let current = adopted.issuedKeys?.first(where:{ $0.id == key.id }),
                  current.keyID == key.keyID, current.state == (mode == "off" ? .paused : .active),
                  current.bundleCipher == key.bundleCipher,
                  Set(current.effectiveNumberIDs ?? []) == Set(key.numberIDs),
                  current.access == key.requestedAccess else { throw Failure.invalidResponse }
        }
        adopted.lastSynced = Date()
        try adopted.validate()
        try checkpoint(adopted) // Adopt only a verified snapshot; source stays in archive.
        return adopted
    }
}
