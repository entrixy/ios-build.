import XCTest
@testable import EntrixyCore
@testable import Entrixy

private final class BackupStorage: StateStorage {
    var state: SavedState?
    var fails = false
    var beforeSave: ((SavedState) throws -> Void)?
    init(_ state: SavedState) { self.state = state }
    func load() throws -> SavedState? { state }
    func save(_ state: SavedState) throws {
        try beforeSave?(state)
        if fails { throw KeychainStore.Failure(status: -1) }
        self.state = state
    }
}
private final class BackupOwnerAPI: OwnerTransport {
    var calls: [(String, Bool)] = []
    var failServer: String?
    var claimError: Error?
    var syncServers: [String] = []
    var absentReservations = Set<String>()
    var probeServers: [String] = []
    var allowProbe = true
    func registrationReservationIsAbsent(server:String,credentials:OwnerCredentials) async throws -> Bool {
        probeServers.append(server)
        return allowProbe && absentReservations.contains(server)
    }
    var beforeClaim: (() -> Void)?
    var beforeDryRun: (() -> Void)?
    func register(server: String, accessCode: String) async throws -> OwnerCredentials { throw BackupFailure.invalidPayload }
    func sync(server: String, credentials: OwnerCredentials, fingerprint: String) async throws -> Data { syncServers.append(server); throw BackupFailure.invalidPayload }
    func mutate(server: String, credentials: OwnerCredentials, fingerprint: String, operation: OwnerOperation, body: Data) async throws -> Data {
        XCTAssertEqual(operation, .hostClaim)
        let json = try JSONSerialization.jsonObject(with: body) as! [String: Any]
        let dry = json["dry_run"] as? Int == 1
        calls.append((server, dry))
        if absentReservations.contains(server) { throw OwnerAPI.Failure(status:401,code:"auth") }
        if let claimError { throw claimError }
        if server == failServer { throw URLError(.notConnectedToInternet) }
        if dry { beforeDryRun?() } else { beforeClaim?() }
        return Data(#"{"ok":1,"claim":"moved"}"#.utf8)
    }
}
private final class BackupGuestMover: GuestMigrationTransport {
    var calls = 0
    var fail = false
    var fingerprints: [(String, String)] = []
    func move(invite: GuestInvite, oldFingerprint: String, newFingerprint: String) async throws {
        calls += 1; fingerprints.append((oldFingerprint, newFingerprint))
        if fail { throw URLError(.networkConnectionLost) }
    }
}

@MainActor
final class BackupTests: XCTestCase {
    private let targetIdentity = Data(repeating: 13, count: 32)
    private func audioFixture() -> (AppSoundCenter,UserDefaults,URL,String) {
        let suite = "com.entrixy.tests.backup-sounds." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        return (AppSoundCenter(defaults:defaults,directory:directory),defaults,directory,suite)
    }
    private func pendingOwnerSource() throws -> SavedState {
        var state = try source()
        var owner = state.owners![0]
        var object = try OwnerObject(masterKey:owner.masterKey,label:"Frozen object",kind:"call",phone:"+12025550123")
        object.numberID = 7; object.pending = nil; object.available = true
        owner.objects = [object]; owner.hostLabel = "Frozen owner"
        owner.lastSynced = Date(timeIntervalSince1970:1_700_000_000)
        owner.privacyNetworks = [try PrivacyNetwork(ssid:"Frozen owner network")]
        var key = try OwnerIssuedKey(owner:owner,label:"Frozen guest",numberIDs:[7],welcome:"Frozen welcome",nativeOnly:false,confirmation:true)
        key.keyID = 21; key.pending = nil; key.state = .paused
        owner.issuedKeys = [key]; owner.queueKeySettings(key.id)
        owner.recoveryPlan = try OwnerRecoveryPlan(owner:owner)
        state.owners = [owner]
        state.networkPrivacy = try NetworkPrivacyPreferences(own:[PrivacyNetwork(ssid:"Imported global network")])
        var defaults = OwnerGuestDefaults(); defaults.ownerName = "Imported global name"
        state.ownerGuestDefaults = defaults
        return state
    }
    func testPendingServerRecoveryBackupRequiresVersionTwoAndRejectsDowngradeBeforeAnyClaim() async throws {
        let source = try pendingOwnerSource(), payload = IOSBackupPayload(state:source)
        XCTAssertEqual(payload.version,2); try payload.validate()
        XCTAssertEqual(IOSBackupPayload(state:try self.source()).version,1)
        let api = BackupOwnerAPI(), store = BackupStorage(SavedState(identity:targetIdentity,guests:[]))
        let app = AppModel(storage:store,ownerAPI:api); defer { app.suspend() }
        let manager = BackupManager(app:app,refreshAfterRestore:false)
        for version in [1,3] {
            var corrupt = try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(payload)) as? [String:Any])
            corrupt["version"] = version
            let encrypted = try BackupEnvelope.seal(JSONSerialization.data(withJSONObject:corrupt),password:"test-password")
            do { try await manager.inspect(encrypted,password:"test-password"); XCTFail("Unsupported recovery schema was accepted") }
            catch { }
            XCTAssertNil(manager.preview); XCTAssertNil(app.backupPlan()); XCTAssertTrue(api.calls.isEmpty)
            XCTAssertEqual(store.state?.identity,targetIdentity)
        }
    }
    func testPendingServerRecoverySurvivesBackupClaimWithoutChangingFrozenMetadata() async throws {
        let source = try pendingOwnerSource(), original = try XCTUnwrap(source.owners?.first)
        let api = BackupOwnerAPI(), store = BackupStorage(SavedState(identity:targetIdentity,guests:[]))
        let app = AppModel(storage:store,ownerAPI:api); defer { app.suspend() }
        let manager = BackupManager(app:app,refreshAfterRestore:false)
        try await inspect(source,manager:manager); await manager.restore()
        XCTAssertNil(app.backupPlan()); XCTAssertEqual(app.owners.first,original)
        XCTAssertEqual(store.state?.identity,targetIdentity)
        try XCTUnwrap(app.owners.first).validate()
        XCTAssertFalse(app.ownerAccessIsUsable(original.server))
        XCTAssertTrue(try XCTUnwrap(manager.message).contains("Восстановление данных сервера не завершено"))
        XCTAssertEqual(api.calls.map(\.1),[true,false])
    }
    func testPendingOwnerBlocksOnlyItsActionsAndSyncWithoutErasingTheCheckpoint() async throws {
        let pending = try XCTUnwrap(pendingOwnerSource().owners?.first)
        var healthy = try XCTUnwrap(source().owners?.last)
        var otherObject = try OwnerObject(masterKey:healthy.masterKey,label:"Other server",kind:"call",phone:"+12025550124")
        otherObject.numberID = 9; otherObject.pending = nil; otherObject.available = true; healthy.objects = [otherObject]
        let api = BackupOwnerAPI(), store = BackupStorage(SavedState(identity:targetIdentity,guests:[],owners:[pending,healthy]))
        let app = AppModel(storage:store,ownerAPI:api); defer { app.suspend() }
        let object = try XCTUnwrap(pending.objects?.first)
        XCTAssertFalse(app.ownerAccessIsUsable(pending.server)); XCTAssertTrue(app.ownerAccessIsUsable(healthy.server))
        XCTAssertNil(app.ownerActionIntent(server:pending.server,objectID:object.id))
        XCTAssertEqual(app.objectAvailability(.owned(pending,object)),.offline)
        XCTAssertEqual(app.objectAvailability(.owned(healthy,otherObject)),.ready)
        let changed = await app.renameOwnerObject(server:pending.server,objectID:object.id,label:"Must not replace the frozen source")
        XCTAssertFalse(changed); XCTAssertTrue(api.calls.isEmpty)
        await app.refreshOwners()
        XCTAssertFalse(api.syncServers.contains(pending.server)); XCTAssertTrue(api.syncServers.contains(healthy.server))
        XCTAssertEqual(app.owners.first,pending); XCTAssertEqual(store.state?.owners?.first,pending)
        XCTAssertTrue(app.journal.isEmpty)
    }
    func testEncryptedExportContainsActualAudioAndSoundPreferences() async throws {
        let (sounds,defaults,directory,suite) = audioFixture()
        defer { defaults.removePersistentDomain(forName:suite); try? FileManager.default.removeItem(at:directory) }
        let sample = try Data(contentsOf:XCTUnwrap(sounds.defaultURL(.success)))
        let material = try EventSoundBackup(volume:0.45,muted:["message"],samples:["success":sample])
        let stage = try sounds.prepareRestore(material); try sounds.commitRestore(stage,commitAccess:{})
        let store = BackupStorage(try source()), api = BackupOwnerAPI(), app = AppModel(storage:store,ownerAPI:api); defer { app.suspend() }
        let manager = BackupManager(app:app,refreshAfterRestore:false,sounds:sounds)
        let encrypted = try await manager.export(password:"test-password")
        let decoded = try JSONDecoder().decode(IOSBackupPayload.self,from:BackupEnvelope.open(encrypted,password:"test-password"))
        XCTAssertEqual(decoded.eventSounds,material); XCTAssertEqual(decoded.owners.map(\.masterKey),store.state?.owners?.map(\.masterKey))
        XCTAssertTrue(api.calls.isEmpty)
    }
    func testCorruptAudioIsRejectedBeforeSavingPlanOrClaimingAnyOwner() async throws {
        let (sounds,defaults,directory,suite) = audioFixture()
        defer { defaults.removePersistentDomain(forName:suite); try? FileManager.default.removeItem(at:directory) }
        sounds.setVolume(0.6); let before = try sounds.backupMaterial()
        let corrupt = try EventSoundBackup(volume:0.2,muted:[],samples:["tap":Data("not audio".utf8)])
        let payload = IOSBackupPayload(state:try source(),eventSounds:corrupt)
        let bytes = try BackupEnvelope.seal(JSONEncoder().encode(payload),password:"test-password")
        let store = BackupStorage(SavedState(identity:targetIdentity,guests:[])), api = BackupOwnerAPI(), app = AppModel(storage:store,ownerAPI:api); defer { app.suspend() }
        let manager = BackupManager(app:app,refreshAfterRestore:false,sounds:sounds)
        do { try await manager.inspect(bytes,password:"test-password"); XCTFail("invalid audio accepted") } catch { }
        XCTAssertNil(manager.preview); XCTAssertNil(app.backupPlan()); XCTAssertTrue(api.calls.isEmpty)
        XCTAssertEqual(store.state?.identity,targetIdentity); XCTAssertEqual(try sounds.backupMaterial(),before)
    }
    func testFailedFinalSaveRollsBackAudioAndResumeKeepsOwnerClaimCheckpoints() async throws {
        let (sounds,defaults,directory,suite) = audioFixture()
        defer { defaults.removePersistentDomain(forName:suite); try? FileManager.default.removeItem(at:directory) }
        sounds.setVolume(0.7); let previous = try sounds.backupMaterial()
        let sample = try Data(contentsOf:XCTUnwrap(sounds.defaultURL(.success)))
        let material = try EventSoundBackup(volume:0.3,muted:["tap"],samples:["success":sample])
        let payload = IOSBackupPayload(state:try source(),eventSounds:material)
        let bytes = try BackupEnvelope.seal(JSONEncoder().encode(payload),password:"test-password")
        let store = BackupStorage(SavedState(identity:targetIdentity,guests:[])), api = BackupOwnerAPI(), app = AppModel(storage:store,ownerAPI:api); defer { app.suspend() }
        let manager = BackupManager(app:app,refreshAfterRestore:false,sounds:sounds)
        try await manager.inspect(bytes,password:"test-password")
        store.beforeSave = { state in if state.pendingRestore == nil { throw KeychainStore.Failure(status:-1) } }
        await manager.restore()
        XCTAssertEqual(app.backupPlan()?.restoredOwners.count,2); XCTAssertEqual(try sounds.backupMaterial(),previous)
        let claims = api.calls.count
        store.beforeSave = nil; await manager.restore()
        XCTAssertEqual(api.calls.count,claims); XCTAssertNil(app.backupPlan()); XCTAssertEqual(try sounds.backupMaterial(),material)
        XCTAssertEqual(store.state?.identity,targetIdentity)
    }
    func testPendingRecoveryOfAbsentRegistrationStillChecksEveryOwnerBeforeAnyMove() async throws {
        var original = try source()
        original.owners![0].recoveryPlan = try OwnerRecoveryPlan(owner:original.owners![0])
        let store = BackupStorage(SavedState(identity:targetIdentity,guests:[])), api = BackupOwnerAPI()
        api.absentReservations.insert("first.invalid"); api.failServer = "second.invalid"
        let app = AppModel(storage:store,ownerAPI:api); defer { app.suspend() }
        let manager = BackupManager(app:app,refreshAfterRestore:false)
        try await inspect(original,manager:manager)
        await manager.restore()
        XCTAssertEqual(api.probeServers,["first.invalid"])
        XCTAssertEqual(api.calls.map(\.0),["first.invalid","second.invalid"])
        XCTAssertTrue(api.calls.allSatisfy(\.1)); XCTAssertTrue(app.owners.isEmpty)
        XCTAssertEqual(store.state?.identity,targetIdentity)
        XCTAssertNotNil(store.state?.pendingRestore)
        api.failServer = nil
        await manager.restore()
        XCTAssertNil(store.state?.pendingRestore)
        let owner = try XCTUnwrap(app.owners.first { $0.server == "first.invalid" })
        XCTAssertEqual(owner.recoveryPlan,original.owners![0].recoveryPlan)
        XCTAssertEqual(owner.masterKey,original.owners![0].masterKey)
        XCTAssertEqual(store.state?.identity,targetIdentity)
        XCTAssertEqual(api.probeServers,["first.invalid","first.invalid","first.invalid"])
    }
    func testUnknownRegistrationWithoutSupportedProbeNeverBypassesPreflight() async throws {
        var original = try source()
        original.owners![0].recoveryPlan = try OwnerRecoveryPlan(owner:original.owners![0])
        let store = BackupStorage(SavedState(identity:targetIdentity,guests:[])), api = BackupOwnerAPI()
        api.absentReservations.insert("first.invalid"); api.allowProbe = false
        let app = AppModel(storage:store,ownerAPI:api); defer { app.suspend() }
        let manager = BackupManager(app:app,refreshAfterRestore:false)
        try await inspect(original,manager:manager)
        await manager.restore()
        XCTAssertEqual(api.calls.count,1); XCTAssertTrue(api.calls.allSatisfy(\.1))
        XCTAssertTrue(app.owners.isEmpty); XCTAssertNotNil(store.state?.pendingRestore)
        XCTAssertEqual(store.state?.identity,targetIdentity)
    }
    func testCancellationAndBackgroundKeepCurrentAcknowledgementButStopRemainingMovesUntilExplicitRelaunch() async throws {
        for background in [false,true] {
            let original = try source(guests:true), store = BackupStorage(SavedState(identity:targetIdentity,guests:[]))
            let api = BackupOwnerAPI(), mover = BackupGuestMover()
            let app = AppModel(storage:store,ownerAPI:api)
            let manager = BackupManager(app:app,guestMover:mover,refreshAfterRestore:false)
            try await inspect(original,manager:manager)
            api.beforeClaim = {
                if background { app.entryDidBackground() }
                else { withUnsafeCurrentTask { $0?.cancel() } }
            }
            let task = Task { await manager.restore() }; await task.value
            XCTAssertEqual(api.calls.filter { !$0.1 }.map(\.0),["first.invalid"])
            XCTAssertEqual(mover.calls,0)
            XCTAssertEqual(store.state?.pendingRestore?.restoredOwners,["first.invalid"])
            XCTAssertEqual(store.state?.owners?.map(\.server),["first.invalid"])
            XCTAssertEqual(store.state?.identity,targetIdentity)
            XCTAssertFalse(manager.busy); XCTAssertFalse(app.ownerBusy)
            app.suspend(); api.beforeClaim = nil
            let reopened = AppModel(storage:store,ownerAPI:api); defer { reopened.suspend() }
            let continuation = BackupManager(app:reopened,guestMover:mover,refreshAfterRestore:false)
            await continuation.restore()
            XCTAssertNil(store.state?.pendingRestore)
            XCTAssertEqual(api.calls.filter { !$0.1 }.map(\.0),["first.invalid","second.invalid"])
            XCTAssertEqual(mover.calls,1); XCTAssertEqual(store.state?.identity,targetIdentity)
        }
    }
    func testStoppingDuringPreflightNeverMovesAnyAccessOrCompletesPreflight() async throws {
        for background in [false,true] {
            let store = BackupStorage(SavedState(identity:targetIdentity,guests:[])), api = BackupOwnerAPI()
            let app = AppModel(storage:store,ownerAPI:api); defer { app.suspend() }
            let manager = BackupManager(app:app,refreshAfterRestore:false)
            try await inspect(source(),manager:manager)
            api.beforeDryRun = {
                if background { app.entryDidBackground() }
                else { withUnsafeCurrentTask { $0?.cancel() } }
            }
            let task = Task { await manager.restore() }; await task.value
            XCTAssertEqual(api.calls.count,1); XCTAssertTrue(api.calls.allSatisfy(\.1))
            XCTAssertTrue(app.owners.isEmpty)
            XCTAssertEqual(store.state?.pendingRestore?.preflightDone,false)
            XCTAssertEqual(store.state?.pendingRestore?.restoredOwners,[])
            XCTAssertEqual(store.state?.identity,targetIdentity)
        }
    }
    func testCancelledTransportShowsSavedContinuationInsteadOfANetworkFailure() {
        for error in [CancellationError() as Error,URLError(.cancelled),BackupFailure.interrupted] {
            XCTAssertEqual(BackupManager.restoreFailureMessage(error),ProductText.string("ios_system_backup_transfer_stopped"))
        }
    }
    private func source(guests: Bool = false) throws -> SavedState {
        let credentials = try OwnerCredentials(deviceID: String(repeating: "a", count: 32), deviceSecret: String(repeating: "b", count: 64))
        var a = try OwnerAccount(server: "first.invalid"), b = try OwnerAccount(server: "second.invalid")
        a.credentials = credentials; b.credentials = credentials
        let invite = try GuestInvite.parse("https://guest.invalid/key#" + String(repeating: "A", count: 32) + GuestCrypto.base64URL(Data(repeating: 9, count: 32)))
        return SavedState(identity: Data(repeating: 71, count: 32), guests: guests ? [SavedGuest(invite: invite)] : [], owners: [a, b])
    }
    private func inspect(_ source: SavedState, manager: BackupManager) async throws {
        let bytes = try BackupEnvelope.seal(JSONEncoder().encode(IOSBackupPayload(state: source)), password: "test-password")
        try await manager.inspect(bytes, password: "test-password")
    }
    func testInspectAndFailedPreflightNeverMoveOrReplaceTargetIdentity() async throws {
        let store = BackupStorage(SavedState(identity: targetIdentity, guests: [])), api = BackupOwnerAPI()
        let app = AppModel(storage: store, ownerAPI: api)
        let manager = BackupManager(app: app, guestMover: BackupGuestMover(), refreshAfterRestore: false)
        try await inspect(source(), manager: manager)
        XCTAssertTrue(api.calls.isEmpty)
        XCTAssertNil(store.state?.pendingRestore)
        api.failServer = "second.invalid"
        await manager.restore()
        XCTAssertEqual(api.calls.count, 2)
        XCTAssertTrue(api.calls.allSatisfy { $0.1 })
        XCTAssertEqual(store.state?.identity, targetIdentity)
        XCTAssertTrue(app.owners.isEmpty)
        XCTAssertNotNil(store.state?.pendingRestore)
    }
    func testPlanSaveFailureSendsNothing() async throws {
        let store = BackupStorage(SavedState(identity: targetIdentity, guests: [])), api = BackupOwnerAPI()
        let app = AppModel(storage: store, ownerAPI: api)
        let manager = BackupManager(app: app, refreshAfterRestore: false)
        try await inspect(source(), manager: manager)
        store.fails = true
        await manager.restore()
        XCTAssertTrue(api.calls.isEmpty)
        XCTAssertNil(app.backupPlan())
        XCTAssertFalse(app.ownerBusy)
    }
    func testLostGuestReplyResumesFromDurableOwnerCheckpointsAfterRelaunch() async throws {
        let store = BackupStorage(SavedState(identity: targetIdentity, guests: [])), api = BackupOwnerAPI(), mover = BackupGuestMover()
        let source = try source(guests: true)
        let app = AppModel(storage: store, ownerAPI: api)
        let manager = BackupManager(app: app, guestMover: mover, refreshAfterRestore: false)
        try await inspect(source, manager: manager)
        mover.fail = true
        await manager.restore()
        XCTAssertEqual(app.owners.count, 2)
        XCTAssertEqual(store.state?.pendingRestore?.restoredOwners.count, 2)
        XCTAssertTrue(app.guests.isEmpty)
        let claimCount = api.calls.count
        let relaunched = AppModel(storage: store, ownerAPI: api)
        mover.fail = false
        let resumed = BackupManager(app: relaunched, guestMover: mover, refreshAfterRestore: false)
        await resumed.restore()
        XCTAssertNil(store.state?.pendingRestore)
        XCTAssertEqual(api.calls.count, claimCount)
        XCTAssertEqual(relaunched.guests.count, 1)
        XCTAssertEqual(store.state?.identity, targetIdentity)
        XCTAssertNotEqual(mover.fingerprints[0].0, mover.fingerprints[0].1)
        XCTAssertEqual(mover.fingerprints[0].1, try MigrationFingerprint.ios(identity: targetIdentity, server: "guest.invalid"))
        XCTAssertTrue(relaunched.journal.isEmpty)
    }
    func testRejectedRestoreExplainsCauseWithoutMovingOrLosingSourceCredentials() async throws {
        let failures: [(Error,String)] = [
            (OwnerAPI.Failure(status:401,code:"auth"),"Сервер не принял данные доступа"),
            (OwnerAPI.Failure(status:429,code:"move_too_soon"),"Сервер пока запрещает повторный перенос"),
            (GuestAPI.Failure(status:0,code:"network_policy_blocked"),"Подключение к серверу запрещено настройками сети")
        ]
        for (failure,reason) in failures {
            let store = BackupStorage(SavedState(identity:targetIdentity,guests:[])), api = BackupOwnerAPI()
            let app = AppModel(storage:store,ownerAPI:api); defer { app.suspend() }
            let manager = BackupManager(app:app,refreshAfterRestore:false)
            let original = try source()
            try await inspect(original,manager:manager)
            api.claimError = failure
            await manager.restore()
            XCTAssertTrue(try XCTUnwrap(manager.message).contains(reason))
            XCTAssertEqual(api.calls.count,1); XCTAssertTrue(api.calls.allSatisfy { $0.1 })
            XCTAssertTrue(app.owners.isEmpty)
            XCTAssertEqual(store.state?.identity,targetIdentity)
            XCTAssertEqual(store.state?.pendingRestore?.payload.owners.map(\.masterKey),original.owners?.map(\.masterKey))
            XCTAssertEqual(store.state?.pendingRestore?.payload.owners.map(\.credentials),original.owners?.map(\.credentials))
            api.claimError = nil
            await manager.restore()
            XCTAssertNil(app.backupPlan()); XCTAssertEqual(app.owners.count,2)
        }
    }
    func testNetworkFailureExplainsRetryAndKeepsOriginalPlan() async throws {
        let store = BackupStorage(SavedState(identity: targetIdentity, guests: [])), api = BackupOwnerAPI()
        let app = AppModel(storage: store, ownerAPI: api); defer { app.suspend() }
        let manager = BackupManager(app: app, refreshAfterRestore: false)
        let original = try source()
        try await inspect(original, manager: manager)
        api.failServer = original.owners![0].server
        await manager.restore()
        XCTAssertTrue(try XCTUnwrap(manager.message).contains("Проверьте подключение к интернету"))
        XCTAssertTrue(try XCTUnwrap(manager.message).contains("«Продолжить»"))
        XCTAssertEqual(store.state?.identity, targetIdentity)
        XCTAssertEqual(store.state?.pendingRestore?.payload.owners.map(\.masterKey), original.owners?.map(\.masterKey))
        XCTAssertTrue(app.owners.isEmpty)
        XCTAssertTrue(api.calls.allSatisfy { $0.1 })
        api.failServer = nil
        await manager.restore()
        XCTAssertNil(app.backupPlan())
        XCTAssertEqual(app.owners.count, original.owners?.count)
    }
    func testClaimAcknowledgementWriteFailureRetainsSourcePlan() async throws {
        let store = BackupStorage(SavedState(identity: targetIdentity, guests: [])), api = BackupOwnerAPI()
        let app = AppModel(storage: store, ownerAPI: api)
        let manager = BackupManager(app: app, refreshAfterRestore: false)
        try await inspect(source(), manager: manager)
        api.beforeClaim = { store.fails = true }
        await manager.restore()
        XCTAssertTrue(app.owners.isEmpty)
        XCTAssertEqual(store.state?.pendingRestore?.payload.owners.count, 2)
        XCTAssertEqual(store.state?.pendingRestore?.restoredOwners.count, 0)
        XCTAssertEqual(api.calls.filter { !$0.1 }.count, 1)
        store.fails = false; api.beforeClaim = nil
        await manager.restore()
        XCTAssertEqual(app.owners.count, 2)
        XCTAssertNil(app.backupPlan())
        XCTAssertEqual(store.state?.identity, targetIdentity)
    }
    func testConflictingOwnerRefusesBeforeMigration() async throws {
        let source = try source()
        var conflict = try OwnerAccount(server: "first.invalid")
        conflict.credentials = source.owners![0].credentials
        let store = BackupStorage(SavedState(identity: targetIdentity, guests: [], owners: [conflict])), api = BackupOwnerAPI()
        let app = AppModel(storage: store, ownerAPI: api)
        let manager = BackupManager(app: app, refreshAfterRestore: false)
        do { try await inspect(source, manager: manager); XCTFail("Different master key must not be overwritten") }
        catch { }
        XCTAssertTrue(api.calls.isEmpty)
        XCTAssertNil(manager.preview)
        XCTAssertEqual(app.owners[0].masterKey, conflict.masterKey)
    }
    func testExistingOwnerReceivesAllMissingBackupSecretsAndConflictsStopBeforeClaims() async throws {
        var sourceOwner = try OwnerAccount(server: "first.invalid")
        sourceOwner.credentials = try OwnerCredentials(deviceID: String(repeating: "a", count: 32), deviceSecret: String(repeating: "b", count: 64))
        var first = try OwnerObject(masterKey: sourceOwner.masterKey, label: "Ворота", kind: "call", phone: "+15550000001")
        first.numberID = 7; first.pending = nil; first.available = true
        var second = try OwnerObject(masterKey: sourceOwner.masterKey, label: "Калитка", kind: "call", phone: "+15550000002")
        second.numberID = 8; second.pending = nil; second.available = true
        sourceOwner.objects = [first, second]
        var key = try OwnerIssuedKey(owner: sourceOwner, label: "Друг", numberIDs: [7,8], welcome: "", nativeOnly: false, confirmation: true)
        key.keyID = 17; key.pending = nil; key.state = .active; sourceOwner.issuedKeys = [key]
        var existing = sourceOwner; existing.objects = [first]; existing.issuedKeys = []
        let store = BackupStorage(SavedState(identity: targetIdentity, guests: [], owners: [existing])), api = BackupOwnerAPI()
        let app = AppModel(storage: store, ownerAPI: api)
        let manager = BackupManager(app: app, guestMover: BackupGuestMover(), refreshAfterRestore: false)
        try await inspect(SavedState(identity: Data(repeating: 71, count: 32), guests: [], owners: [sourceOwner]), manager: manager)
        await manager.restore()
        XCTAssertNil(store.state?.pendingRestore)
        XCTAssertEqual(app.owners[0].objects?.count, 2)
        XCTAssertEqual(app.owners[0].issuedKeys?.first?.wrappedSecrets, key.wrappedSecrets)
        XCTAssertEqual(app.owners[0].objects?.first?.wrappedKey, first.wrappedKey)
        XCTAssertEqual(store.state?.identity, targetIdentity)
        XCTAssertEqual(api.calls.count, 2)
        var conflict = sourceOwner
        conflict.issuedKeys![0].grantedAccess?["7"] = try KeyObjectAccess(depth: 1, pool: 3)
        let before = api.calls.count
        do {
            try await inspect(SavedState(identity: Data(repeating: 71, count: 32), guests: [], owners: [conflict]), manager: manager)
            XCTFail("Conflicting owner access must be refused before a server claim")
        } catch {}
        XCTAssertEqual(api.calls.count, before)
        XCTAssertNil(store.state?.pendingRestore)
    }

}
