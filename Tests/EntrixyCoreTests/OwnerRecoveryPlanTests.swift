import XCTest
@testable import EntrixyCore

final class OwnerRecoveryPlanTests: XCTestCase {
    private func fixture(paused: Bool = false) throws -> OwnerAccount {
        var owner = try OwnerAccount(server:"recovery.invalid")
        owner.credentials = try OwnerCredentials(deviceID:String(repeating:"a",count:32),deviceSecret:String(repeating:"b",count:64))
        owner.registrationPhase = nil
        var first = try OwnerObject(masterKey:owner.masterKey,label:"First",kind:"call",phone:"+12025550123")
        first.numberID = 7; first.pending = nil; first.available = true
        var second = try OwnerObject(masterKey:owner.masterKey,label:"Second",kind:"call",phone:"+12025550124")
        second.numberID = 8; second.pending = nil; second.available = true
        owner.objects = [first,second]
        let rights = try KeyObjectAccess(nativeOnly:false,depth:2,pool:3)
        var key = try OwnerIssuedKey(owner:owner,label:"Original guest",numberIDs:[7,8],welcome:"Preserve me",nativeOnly:false,confirmation:true,access:[7:rights,8:rights])
        key.keyID = 21; key.pending = nil; key.state = paused ? .paused : .active
        key.effectiveNumberIDs = [7,8]
        key.access = ["7":try KeyObjectAccess(nativeOnly:true,depth:1,pool:2),"8":rights]
        owner.issuedKeys = [key]
        try owner.validate(); return owner
    }
    func testCompleteOwnerSnapshotAndPendingPlanSurvivePersistenceWithoutNestedHistories() throws {
        var owner = try fixture()
        var settings = OwnerServerSettings(); settings.accessCode = "synthetic-code"; settings.accountEmail = "owner@example.test"
        owner.serverSettings = settings; owner.hostLabel = "Original owner"
        owner.privacyNetworks = [try PrivacyNetwork(ssid:"Original home")]
        owner.reservedGuestIDs = [123,124]
        let key = try GuestCrypto.decrypt(key:owner.masterKey,envelope:owner.objects![0].wrappedKey)
        owner.objects![0].avatarCipher = try GuestCrypto.encrypt(key:key,plaintext:Data([1,2,3]))
        let original = owner
        let plan = try OwnerRecoveryPlan(owner:owner)
        owner.recoveryPlan = plan
        let reopened = try JSONDecoder().decode(OwnerAccount.self,from:JSONEncoder().encode(owner))
        try reopened.validate()
        let source = try XCTUnwrap(reopened.recoveryPlan).sourceOwner()
        XCTAssertEqual(source,original)
        XCTAssertEqual(source.serverSettings?.accessCode,"synthetic-code")
        XCTAssertEqual(source.objects?.first?.avatarCipher,original.objects?.first?.avatarCipher)
        XCTAssertEqual(source.reservedGuestIDs,[123,124])
        XCTAssertNil(source.recoveryPlan); XCTAssertNil(source.recoveryArchives)
    }
    func testArchiveRetainsUnrestorableRowsAndMetadataAfterNewIDsAreAdopted() throws {
        let original = try fixture()
        var plan = try OwnerRecoveryPlan(owner:original)
        try plan.recordObject(original.objects![0].id,numberID:1001,owner:original)
        _ = try plan.prepareKey(original.issuedKeys![0].id,owner:original)
        try plan.recordKey(original.issuedKeys![0].id,keyID:2001,owner:original)
        var adopted = original
        adopted.objects = plan.restoredObjects; adopted.issuedKeys = plan.restoredKeys
        adopted.delegatedKeys = []; adopted.recoveryArchives = [plan]
        let reopened = try JSONDecoder().decode(OwnerAccount.self,from:JSONEncoder().encode(adopted))
        try reopened.validate()
        XCTAssertEqual(reopened.objects?.map(\.numberID),[1001])
        XCTAssertEqual(try reopened.recoveryArchives?.first?.sourceOwner(),original)
        XCTAssertEqual(reopened.recoveryArchives?.first?.sourceObjects.count,2)
        let subsequent = try OwnerRecoveryPlan(owner:reopened)
        XCTAssertNil(try subsequent.sourceOwner().recoveryArchives,"Do not copy history recursively into each new snapshot")
        XCTAssertEqual(reopened.recoveryArchives?.count,1,"Existing recovery archives must stay on the current account")
    }
    func testPendingSnapshotRejectsConcurrentAncillaryEditsAndNestedRecoveryData() throws {
        var owner = try fixture()
        let plan = try OwnerRecoveryPlan(owner:owner)
        owner.recoveryPlan = plan; owner.hostLabel = "Changed during recovery"
        XCTAssertThrowsError(try owner.validate())
        owner.hostLabel = nil
        var encoded = try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(plan)) as? [String:Any])
        encoded["sourceSnapshot"] = try JSONEncoder().encode(owner).base64EncodedString()
        let nested = try JSONDecoder().decode(OwnerRecoveryPlan.self,from:JSONSerialization.data(withJSONObject:encoded))
        XCTAssertThrowsError(try nested.validate(owner:owner))
    }
    func testOwnershipDenialPersistsWithoutAllowingRecoveryRequests() throws {
        var owner = try fixture()
        let plan = try OwnerRecoveryPlan(owner:owner)
        owner.recoveryPlan = plan; owner.ownershipLost = true
        let saved = try JSONDecoder().decode(OwnerAccount.self,from:JSONEncoder().encode(owner))
        try saved.validate()
        XCTAssertTrue(saved.ownershipLost == true)
        XCTAssertThrowsError(try saved.recoveryPlan?.objectRequest(owner.objects![0].id,owner:saved))
        XCTAssertEqual(try saved.recoveryPlan?.sourceOwner().ownershipLost,nil)
    }
    func testBackupMergePreservesPendingCheckpointAndRejectsDivergingProgress() throws {
        let original = try fixture()
        var pending = original; pending.recoveryPlan = try OwnerRecoveryPlan(owner:original)
        let imported = try original.mergingBackup(pending)
        XCTAssertEqual(imported.recoveryPlan,pending.recoveryPlan)
        XCTAssertEqual(try pending.mergingBackup(original).recoveryPlan,pending.recoveryPlan)
        var progressed = pending
        try progressed.recoveryPlan!.recordObject(original.objects![0].id,numberID:1001,owner:pending)
        XCTAssertThrowsError(try pending.mergingBackup(progressed),"Do not overwrite durable progress from another backup")
        var denied = pending; denied.ownershipLost = true
        let merged = try denied.mergingBackup(pending)
        XCTAssertTrue(merged.ownershipLost == true,"Only a successful explicit host claim may clear the denial")
        try merged.validate()
    }
    func testCollidingNewNumberIDsNeverOverwriteSourceAndPreserveGuestSecrets() throws {
        let owner = try fixture(), key = try XCTUnwrap(owner.issuedKeys?.first)
        var plan = try OwnerRecoveryPlan(owner:owner)
        let objects = try XCTUnwrap(owner.objects)
        try plan.recordObject(objects[0].id,numberID:8,owner:owner)
        try plan.recordObject(objects[1].id,numberID:7,owner:owner)
        let draft = try plan.prepareKey(key.id,owner:owner)
        XCTAssertEqual(plan.sourceObjects,owner.objects)
        XCTAssertEqual(plan.numberMap,[7:8,8:7])
        XCTAssertEqual(draft.wrappedSecrets,key.wrappedSecrets)
        XCTAssertEqual(draft.guestID,key.guestID)
        XCTAssertEqual(try draft.secrets(masterKey:owner.masterKey).userKey,try key.secrets(masterKey:owner.masterKey).userKey)
        XCTAssertEqual(try draft.secrets(masterKey:owner.masterKey).bundleKey,try key.secrets(masterKey:owner.masterKey).bundleKey)
        let before = try key.bundle(masterKey:owner.masterKey), after = try draft.bundle(masterKey:owner.masterKey)
        XCTAssertEqual(after["welcome"] as? String,"Preserve me")
        XCTAssertEqual((after["obj_keys"] as? [String:String])?["8"],(before["obj_keys"] as? [String:String])?["7"])
        XCTAssertEqual((after["obj_keys"] as? [String:String])?["7"],(before["obj_keys"] as? [String:String])?["8"])
        XCTAssertEqual(draft.requestedAccess?["8"],try KeyObjectAccess(nativeOnly:true,depth:1,pool:2))
        try plan.validate(owner:owner)
    }
    func testCheckpointRelaunchReusesExactlyTheSameEncryptedKeyRequestAndPausedMode() throws {
        let owner = try fixture(paused:true), key = try XCTUnwrap(owner.issuedKeys?.first)
        var plan = try OwnerRecoveryPlan(owner:owner)
        for (index,object) in (owner.objects ?? []).enumerated() { try plan.recordObject(object.id,numberID:101+index,owner:owner) }
        let first = try plan.prepareKey(key.id,owner:owner)
        var reopened = try JSONDecoder().decode(OwnerRecoveryPlan.self,from:JSONEncoder().encode(plan))
        try reopened.validate(owner:owner)
        let retried = try reopened.prepareKey(key.id,owner:owner)
        XCTAssertEqual(first.bundleCipher,retried.bundleCipher)
        XCTAssertEqual(try first.request(masterKey:owner.masterKey),try retried.request(masterKey:owner.masterKey))
        XCTAssertEqual(try reopened.initialMode(for:key.id),"off")
        XCTAssertEqual(try plan.keyRequest(key.id,owner:owner),try reopened.keyRequest(key.id,owner:owner))
        let request = try JSONSerialization.jsonObject(with:reopened.keyRequest(key.id,owner:owner)) as? [String:Any]
        XCTAssertEqual(request?["step"] as? String,"key")
        XCTAssertEqual(request?["initial_mode"] as? String,"off")
        XCTAssertNil(request?["device_secret"])

        try reopened.recordKey(key.id,keyID:900,owner:owner)
        XCTAssertEqual(reopened.restoredKeys.first?.state,.unavailable)
        XCTAssertEqual(reopened.restoredKeys.first?.pending,nil)
        try reopened.validate(owner:owner)
    }
    func testMissingHardwareScopeIsRemovedWithoutExpandingRemainingRights() throws {
        var owner = try fixture()
        let second = owner.objects![1]
        owner.objects![1] = try OwnerObject(importing:second.id,numberID:8,kind:"device",cipher:second.cipher,wrappedKey:second.wrappedKey,masterKey:owner.masterKey)
        var plan = try OwnerRecoveryPlan(owner:owner)
        XCTAssertEqual(plan.recoverableObjects.count,1)
        XCTAssertThrowsError(try plan.objectRequest(second.id,owner:owner))
        try plan.recordObject(owner.objects![0].id,numberID:81,owner:owner)
        let draft = try plan.prepareKey(owner.issuedKeys![0].id,owner:owner)
        XCTAssertEqual(draft.numberIDs,[81])
        XCTAssertEqual(try draft.bundle(masterKey:owner.masterKey)["obj_ids"] as? [Int],[81])
        XCTAssertEqual(Set((try draft.bundle(masterKey:owner.masterKey)["obj_keys"] as? [String:String] ?? [:]).keys),["81"])
        XCTAssertEqual(draft.requestedAccess?["81"]?.depth,1)
        XCTAssertEqual(draft.requestedAccess?["81"]?.pool,2)
        XCTAssertTrue(draft.requestedAccess?["81"]?.nativeOnly == true)
        XCTAssertEqual(plan.sourceObjects.count,2,"Manual recovery material must remain protected in the plan")
    }
    func testWrongOwnerChangedSourceAndDuplicateAcknowledgementsAreRejected() throws {
        let owner = try fixture()
        var plan = try OwnerRecoveryPlan(owner:owner)
        let object = owner.objects![0]
        var changed = owner; changed.ownershipLost = true
        XCTAssertThrowsError(try plan.objectRequest(object.id,owner:changed))
        changed = owner; changed.objects![0].localPhone = "+12025550199"
        XCTAssertThrowsError(try plan.objectRequest(object.id,owner:changed))
        try plan.recordObject(object.id,numberID:101,owner:owner)
        XCTAssertThrowsError(try plan.recordObject(object.id,numberID:102,owner:owner))
        XCTAssertThrowsError(try plan.recordObject(owner.objects![1].id,numberID:101,owner:owner))
        XCTAssertEqual(plan.restoredObjects.count,1)
        XCTAssertThrowsError(try plan.checkOwner(fixture()))
    }
    func testCorruptedCheckpointCannotSubstituteScopeOrObjectSecrets() throws {
        let owner = try fixture()
        var plan = try OwnerRecoveryPlan(owner:owner)
        for (index,object) in owner.objects!.enumerated() { try plan.recordObject(object.id,numberID:101+index,owner:owner) }
        _ = try plan.prepareKey(owner.issuedKeys![0].id,owner:owner)
        let original = try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(plan)) as? [String:Any])
        for field in ["restoredObjects","preparedKeys"] {
            var altered = original
            var rows = try XCTUnwrap(altered[field] as? [[String:Any]])
            if field == "restoredObjects" { rows[0]["wrappedKey"] = owner.objects![1].wrappedKey }
            else { rows[0]["numberIDs"] = [99999] }
            altered[field] = rows
            let damaged = try JSONDecoder().decode(OwnerRecoveryPlan.self,from:JSONSerialization.data(withJSONObject:altered))
            XCTAssertThrowsError(try damaged.validate(owner:owner))
        }
        try plan.validate(owner:owner)
    }
    func testRevokedAndUnknownRestrictedModesNeverReissueActiveKeys() throws {
        for state in [OwnerIssuedKey.State.revoked,.restricted,.unavailable] {
            var owner = try fixture(); owner.issuedKeys![0].state = state
            var plan = try OwnerRecoveryPlan(owner:owner)
            for (index,object) in owner.objects!.enumerated() { try plan.recordObject(object.id,numberID:101+index,owner:owner) }
            XCTAssertThrowsError(try plan.prepareKey(owner.issuedKeys![0].id,owner:owner))
            XCTAssertThrowsError(try plan.initialMode(for:owner.issuedKeys![0].id))
            XCTAssertTrue(plan.preparedKeys.isEmpty)
        }
        var legacy = try fixture(); legacy.issuedKeys![0].grantedAccess = nil
        var unknownRights = try OwnerRecoveryPlan(owner:legacy)
        for (index,object) in legacy.objects!.enumerated() { try unknownRights.recordObject(object.id,numberID:101+index,owner:legacy) }
        XCTAssertThrowsError(try unknownRights.prepareKey(legacy.issuedKeys![0].id,owner:legacy),
            "Unknown authority must require review instead of silently changing existing delegation rights")
        XCTAssertTrue(unknownRights.preparedKeys.isEmpty)
    }
}
