import Foundation

/// Frozen, device-private recovery material. Source rows stay separate from new
/// server IDs, which can collide with the old IDs after a database reset.
/// This is preparation only: no registration, transport or physical action.
public struct OwnerRecoveryPlan: Codable, Equatable {
    public let id: UUID
    public let sourceSnapshot: Data
    public let server: String
    public let credentials: OwnerCredentials
    public let masterDigest: String
    public let sourceObjects: [OwnerObject]
    public let sourceKeys: [OwnerIssuedKey]
    public let sourceDelegatedKeys: [OwnerDelegatedKey]
    public private(set) var restoredObjects: [OwnerObject] = []
    public private(set) var preparedKeys: [OwnerIssuedKey] = []
    public private(set) var restoredKeys: [OwnerIssuedKey] = []

    public init(owner: OwnerAccount) throws {
        try owner.validate()
        guard let credentials = owner.credentials, owner.ownershipLost != true,
              owner.recoveryPlan == nil, (owner.recoveryArchives ?? []).count < 10,
              (owner.bleMoves ?? []).isEmpty else { throw GuestCrypto.Failure.invalidEnvelope }
        id = UUID()
        var original = owner; original.recoveryPlan = nil; original.recoveryArchives = nil
        sourceSnapshot = try JSONEncoder().encode(original)
        server = owner.server; self.credentials = credentials
        masterDigest = GuestCrypto.hash(owner.masterKey)
        sourceObjects = owner.objects ?? []; sourceKeys = owner.issuedKeys ?? []
        sourceDelegatedKeys = owner.delegatedKeys ?? []
        try validate(owner:owner)
    }
    /// Full ancillary state remains available when unsupported rows cannot be
    /// adopted into the new server namespace. No nested recovery histories.
    public func sourceOwner() throws -> OwnerAccount {
        guard sourceSnapshot.count <= BackupEnvelope.maxPayloadSize else { throw GuestCrypto.Failure.invalidEnvelope }
        let original = try JSONDecoder().decode(OwnerAccount.self,from:sourceSnapshot)
        guard original.recoveryPlan == nil, original.recoveryArchives == nil else { throw GuestCrypto.Failure.invalidEnvelope }
        try original.validate()
        guard original.server == server, original.credentials == credentials,
              GuestCrypto.hash(original.masterKey) == masterDigest,
              original.objects ?? [] == sourceObjects, original.issuedKeys ?? [] == sourceKeys,
              original.delegatedKeys ?? [] == sourceDelegatedKeys else { throw GuestCrypto.Failure.invalidEnvelope }
        return original
    }
    public func validateArchive(owner: OwnerAccount) throws {
        guard owner.server == server, owner.credentials == credentials,
              GuestCrypto.hash(owner.masterKey) == masterDigest else { throw GuestCrypto.Failure.invalidEnvelope }
        try validate(owner:sourceOwner())
    }
    public func checkOwner(_ owner: OwnerAccount) throws {
        guard owner.server == server, owner.credentials == credentials,
              GuestCrypto.hash(owner.masterKey) == masterDigest,
              owner.ownershipLost != true,
              sourceObjects == (owner.objects ?? []), sourceKeys == (owner.issuedKeys ?? []),
              sourceDelegatedKeys == (owner.delegatedKeys ?? []) else { throw GuestCrypto.Failure.invalidEnvelope }
    }
    public func validate(owner: OwnerAccount) throws {
        let original = try sourceOwner()
        guard owner.server == server, owner.credentials == credentials,
              GuestCrypto.hash(owner.masterKey) == masterDigest else { throw GuestCrypto.Failure.invalidEnvelope }
        var current = owner; current.recoveryPlan = nil; current.recoveryArchives = nil
        // Persist a new denial without changing the frozen recovery source.
        // Requests still use checkOwner(), which refuses ownershipLost=true.
        if current.ownershipLost == true { current.ownershipLost = original.ownershipLost }
        guard original == current else { throw GuestCrypto.Failure.invalidEnvelope }
        guard sourceObjects.count <= 1000, sourceKeys.count <= 1000, sourceDelegatedKeys.count <= 1000,
              restoredObjects.count <= sourceObjects.count, preparedKeys.count <= sourceKeys.count,
              restoredKeys.count <= preparedKeys.count,
              Set(restoredObjects.map(\.id)).count == restoredObjects.count,
              Set(restoredObjects.compactMap(\.numberID)).count == restoredObjects.count,
              Set(preparedKeys.map(\.id)).count == preparedKeys.count,
              Set(restoredKeys.map(\.id)).count == restoredKeys.count,
              Set(restoredKeys.compactMap(\.keyID)).count == restoredKeys.count else { throw GuestCrypto.Failure.invalidEnvelope }
        for actual in restoredObjects {
            guard var expected = recoverableObjects.first(where:{ $0.id == actual.id }),
                  let number = actual.numberID, number > 0 else { throw GuestCrypto.Failure.invalidEnvelope }
            expected.numberID = number; expected.revision = nil; expected.available = true
            guard actual == expected else { throw GuestCrypto.Failure.invalidEnvelope }
        }
        for actual in preparedKeys {
            var fresh = self; fresh.preparedKeys = []; fresh.restoredKeys = []
            var expected = try fresh.prepareKey(actual.id,owner:original)
            guard try GuestCrypto.decrypt(key:actual.secrets(masterKey:owner.masterKey).bundleKey,envelope:actual.bundleCipher)
                    == GuestCrypto.decrypt(key:expected.secrets(masterKey:owner.masterKey).bundleKey,envelope:expected.bundleCipher) else { throw GuestCrypto.Failure.invalidEnvelope }
            expected.bundleCipher = actual.bundleCipher
            guard actual == expected else { throw GuestCrypto.Failure.invalidEnvelope }
        }
        for actual in restoredKeys {
            guard var expected = preparedKeys.first(where:{ $0.id == actual.id }), let id = actual.keyID, id > 0 else { throw GuestCrypto.Failure.invalidEnvelope }
            expected.keyID = id; expected.pending = nil; expected.sent = false; expected.state = .unavailable
            guard actual == expected else { throw GuestCrypto.Failure.invalidEnvelope }
        }
    }
    public var recoverableObjects: [OwnerObject] {
        sourceObjects.filter { $0.kind != "device" && $0.pending == nil && $0.keyRotation == nil && $0.numberID != nil }
    }
    public var numberMap: [Int:Int] {
        var values: [Int:Int] = [:]
        for object in restoredObjects {
            if let old = sourceObjects.first(where:{ $0.id == object.id })?.numberID, let new = object.numberID { values[old] = new }
        }
        return values
    }
    public func objectRequest(_ id: UUID, owner: OwnerAccount) throws -> Data {
        try checkOwner(owner)
        guard var object = recoverableObjects.first(where:{ $0.id == id }),
              !restoredObjects.contains(where:{ $0.id == id }) else { throw GuestCrypto.Failure.invalidEnvelope }
        object.numberID = nil; object.pending = .create; object.sent = false
        var body = try JSONSerialization.jsonObject(with:object.request()) as! [String:Any]
        body["step"] = "object"
        return try JSONSerialization.data(withJSONObject:body,options:.sortedKeys)
    }
    public func keyRequest(_ id: UUID, owner: OwnerAccount) throws -> Data {
        try checkOwner(owner)
        guard let key = preparedKeys.first(where:{ $0.id == id }),
              !restoredKeys.contains(where:{ $0.id == id }) else { throw GuestCrypto.Failure.invalidEnvelope }
        var body = try JSONSerialization.jsonObject(with:key.request(masterKey:owner.masterKey)) as! [String:Any]
        body["step"] = "key"; body["initial_mode"] = try initialMode(for:id)
        return try JSONSerialization.data(withJSONObject:body,options:.sortedKeys)
    }
    public mutating func recordObject(_ id: UUID, numberID: Int, owner: OwnerAccount) throws {
        try checkOwner(owner)
        guard var object = recoverableObjects.first(where:{ $0.id == id }), numberID > 0,
              !restoredObjects.contains(where:{ $0.id == id || $0.numberID == numberID }) else { throw GuestCrypto.Failure.invalidEnvelope }
        object.numberID = numberID; object.revision = nil; object.available = true
        try object.validate(masterKey:owner.masterKey)
        restoredObjects.append(object)
    }
    /// Persist the randomized encrypted request once, BEFORE transmitting it.
    /// Never create another guest identity or radio token during a retry.
    public mutating func prepareKey(_ id: UUID, owner: OwnerAccount) throws -> OwnerIssuedKey {
        try checkOwner(owner)
        if let existing = preparedKeys.first(where:{ $0.id == id }) { return existing }
        guard let source = sourceKeys.first(where:{ $0.id == id }), source.pending == nil,
              source.company == nil, source.accessNeedsReview != true,
              [.active,.paused].contains(source.state) else { throw GuestCrypto.Failure.invalidEnvelope }
        let mapping = numberMap
        let oldScope = source.effectiveNumberIDs ?? source.numberIDs
        let scope = oldScope.compactMap { mapping[$0] }.sorted()
        guard !scope.isEmpty else { throw GuestCrypto.Failure.invalidEnvelope }
        var bundle = try source.bundle(masterKey:owner.masterKey)
        for field in ["obj_keys","obj_keys_prev","obj_epoch","templates","sock","cams"] {
            if let raw = bundle[field] {
                guard let old = raw as? [String:Any] else { throw GuestCrypto.Failure.invalidEnvelope }
                var remapped: [String:Any] = [:]
                for (name,value) in old {
                    if let number = Int(name), oldScope.contains(number), let new = mapping[number] { remapped[String(new)] = value }
                }
                bundle[field] = remapped
            }
        }
        for field in ["obj_ids","streams"] {
            if let raw = bundle[field] {
                guard let old = raw as? [Int] else { throw GuestCrypto.Failure.invalidEnvelope }
                bundle[field] = old.filter { oldScope.contains($0) }.compactMap { mapping[$0] }.sorted()
            }
        }
        if let raw = bundle["ble"] {
            guard let old = raw as? [[String:Any]] else { throw GuestCrypto.Failure.invalidEnvelope }
            bundle["ble"] = try old.compactMap { row -> [String:Any]? in
                let number = try OwnerObject.replyID(row["id"])
                guard oldScope.contains(number), let new = mapping[number] else { return nil }
                var copy = row; copy["id"] = new; return copy
            }
        }
        func remap<T>(_ values: [String:T]?) -> [String:T]? {
            values.map { old in
                var result: [String:T] = [:]
                for (name,value) in old {
                    if let number = Int(name), oldScope.contains(number), let new = mapping[number] { result[String(new)] = value }
                }
                return result
            }
        }
        var draft = source
        draft.numberIDs = scope; draft.effectiveNumberIDs = nil
        draft.grantedAccess = remap(source.grantedAccess)
        draft.access = nil
        // Preserve the smaller of locally granted and last effective rights.
        var rights: [String:KeyObjectAccess] = [:]
        for old in oldScope {
            guard let new = mapping[old] else { continue }
            guard let local = source.grantedAccess?[String(old)] else { throw GuestCrypto.Failure.invalidEnvelope }
            let effective = source.access?[String(old)] ?? local
            rights[String(new)] = try KeyObjectAccess(nativeOnly:local.nativeOnly || effective.nativeOnly,
                depth:min(local.depth,effective.depth),pool:min(local.pool,effective.pool))
        }
        draft.requestedAccess = rights
        draft.automationTemplates = remap(source.automationTemplates)
        draft.bleTokenLifetimes = remap(source.bleTokenLifetimes)
        draft.callPreferences = remap(source.callPreferences)
        draft.streamAllowed = source.streamAllowed.map { $0.filter { oldScope.contains($0) }.compactMap { mapping[$0] }.sorted() }
        let secrets = try source.secrets(masterKey:owner.masterKey)
        draft.bundleCipher = try GuestCrypto.encrypt(key:secrets.bundleKey,
            plaintext:JSONSerialization.data(withJSONObject:bundle,options:.sortedKeys))
        draft.keyID = nil; draft.state = .draft; draft.pending = .keyCreate
        draft.pendingMode = nil; draft.sent = false; draft.objectSettingsToken = nil
        try draft.validate(masterKey:owner.masterKey)
        preparedKeys.append(draft)
        return draft
    }
    public func initialMode(for id: UUID) throws -> String {
        guard let source = sourceKeys.first(where:{ $0.id == id }), [.active,.paused].contains(source.state) else { throw GuestCrypto.Failure.invalidEnvelope }
        return source.state == .paused ? "off" : "auto"
    }
    public mutating func recordKey(_ id: UUID, keyID: Int, owner: OwnerAccount) throws {
        try checkOwner(owner)
        guard var draft = preparedKeys.first(where:{ $0.id == id }), keyID > 0,
              !restoredKeys.contains(where:{ $0.id == id || $0.keyID == keyID }) else { throw GuestCrypto.Failure.invalidEnvelope }
        draft.keyID = keyID; draft.pending = nil; draft.sent = false
        draft.state = .unavailable // Only an authenticated snapshot can activate it.
        try draft.validate(masterKey:owner.masterKey)
        restoredKeys.append(draft)
    }
}
