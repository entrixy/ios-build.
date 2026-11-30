import XCTest
@testable import EntrixyCore
@testable import Entrixy

private final class RecoveryStateStorage: StateStorage {
    var state: SavedState
    var fail = false
    init(_ state: SavedState) { self.state = state }
    func load() throws -> SavedState? { state }
    func save(_ state: SavedState) throws {
        if fail { throw KeychainStore.Failure(status:-1) }
        self.state = state
    }
}

private final class RecoveryModelAPI: OwnerTransport {
    var known = false
    var registrations = 0
    var restores = 0
    var loseRegistrationReply = false
    var afterRegister: (() -> Void)?
    var rows: [[String:Any]] = []
    func register(server:String,accessCode:String) async throws -> OwnerCredentials {
        XCTFail("Must preserve the original reserved identity")
        throw OwnerAPI.Failure(status:400,code:"unexpected")
    }
    func register(server:String,accessCode:String,accountToken:String?,reservation:OwnerCredentials) async throws -> OwnerCredentials {
        registrations += 1; known = true; afterRegister?()
        if loseRegistrationReply { loseRegistrationReply = false; throw URLError(.networkConnectionLost) }
        return reservation
    }
    func supportsOwnerRecovery(server:String) async throws -> Bool { true }
    func supportsResumableRegistration(server:String) async throws -> Bool { true }
    func sync(server:String,credentials:OwnerCredentials,fingerprint:String) async throws -> Data {
        guard known else { throw OwnerAPI.Failure(status:401,code:"auth") }
        return try JSONSerialization.data(withJSONObject:["numbers":rows,"keys":[]])
    }
    func restoreOwnerStep(server:String,credentials:OwnerCredentials,fingerprint:String,body:Data) async throws -> Data {
        restores += 1
        let json = try JSONSerialization.jsonObject(with:body) as! [String:Any]
        XCTAssertEqual(json["step"] as? String,"object")
        rows = [["id":101,"type":json["type"]!,"data_cipher":json["data_cipher"]!]]
        return Data(#"{"id":101}"#.utf8)
    }
    func mutate(server:String,credentials:OwnerCredentials,fingerprint:String,operation:OwnerOperation,body:Data) async throws -> Data {
        XCTFail("Recovery must never call ordinary object or device commands")
        throw OwnerAPI.Failure(status:400,code:"unexpected")
    }
}

@MainActor final class OwnerRecoveryModelTests: XCTestCase {
    private func source() throws -> SavedState {
        var owner = try OwnerAccount(server:"recovery.invalid")
        owner.credentials = try OwnerCredentials(deviceID:String(repeating:"a",count:32),deviceSecret:String(repeating:"b",count:64))
        owner.registrationPhase = nil
        var object = try OwnerObject(masterKey:owner.masterKey,label:"Original long object name",kind:"call",phone:"+12025550123")
        object.numberID = 7; object.pending = nil; object.available = true
        owner.objects = [object]
        return SavedState(identity:Data(repeating:31,count:32),guests:[],owners:[owner])
    }
    func testConfirmationAndDurableCheckpointPrecedeRegistration() async throws {
        let original = try source(), store = RecoveryStateStorage(original), api = RecoveryModelAPI()
        let app = AppModel(storage:store,ownerAPI:api); defer { app.suspend() }
        await app.refreshOwners()
        XCTAssertTrue(app.canOfferOwnerRecovery("recovery.invalid"))
        let declined = await app.ownerRecovery.run(server:"recovery.invalid",confirmed:false)
        XCTAssertFalse(declined); XCTAssertEqual(api.registrations,0); XCTAssertEqual(store.state.owners,original.owners)
        store.fail = true
        let failed = await app.ownerRecovery.run(server:"recovery.invalid",confirmed:true)
        XCTAssertFalse(failed); XCTAssertEqual(api.registrations,0); XCTAssertEqual(api.restores,0)
        XCTAssertEqual(store.state.owners,original.owners); XCTAssertFalse(app.ownerBusy)
    }
    func testLostRegistrationReplyResumesFromDiskWithoutReplacingIdentityOrOriginalData() async throws {
        let original = try source(), store = RecoveryStateStorage(original), api = RecoveryModelAPI()
        let first = AppModel(storage:store,ownerAPI:api)
        await first.refreshOwners(); api.loseRegistrationReply = true
        let interrupted = await first.ownerRecovery.run(server:"recovery.invalid",confirmed:true)
        XCTAssertFalse(interrupted); XCTAssertEqual(api.registrations,1); XCTAssertEqual(api.restores,0)
        let plan = try XCTUnwrap(store.state.owners?.first?.recoveryPlan)
        XCTAssertEqual(try plan.sourceOwner(),original.owners?.first)
        first.suspend()
        let reopened = AppModel(storage:store,ownerAPI:api); defer { reopened.suspend() }
        let completed = await reopened.ownerRecovery.run(server:"recovery.invalid",confirmed:true)
        XCTAssertTrue(completed); XCTAssertEqual(api.registrations,1); XCTAssertEqual(api.restores,1)
        XCTAssertEqual(store.state.identity,original.identity)
        let owner = try XCTUnwrap(store.state.owners?.first)
        XCTAssertNil(owner.recoveryPlan); XCTAssertEqual(owner.credentials,original.owners?.first?.credentials)
        XCTAssertEqual(owner.masterKey,original.owners?.first?.masterKey)
        XCTAssertEqual(owner.objects?.first?.numberID,101)
        XCTAssertEqual(try owner.recoveryArchives?.last?.sourceOwner(),original.owners?.first)
        let summary = try XCTUnwrap(OwnerRecoverySummary(owner:owner))
        XCTAssertEqual(summary.restoredObjects,1); XCTAssertFalse(summary.needsReview)
        XCTAssertEqual(summary.completionMessageKey,"ios_recovery_completed")
        XCTAssertEqual(reopened.ownerRecovery.messages["recovery.invalid"],ProductText.string(summary.completionMessageKey))
    }
    func testBackgroundDuringRegistrationPreservesPlanAndPreventsNextMutation() async throws {
        let store = RecoveryStateStorage(try source()), api = RecoveryModelAPI()
        let app = AppModel(storage:store,ownerAPI:api); defer { app.suspend() }
        await app.refreshOwners()
        api.afterRegister = { app.entryDidBackground() }
        let result = await app.ownerRecovery.run(server:"recovery.invalid",confirmed:true)
        XCTAssertFalse(result); XCTAssertEqual(api.registrations,1); XCTAssertEqual(api.restores,0)
        XCTAssertNotNil(store.state.owners?.first?.recoveryPlan)
        XCTAssertFalse(app.ownerBusy)
    }
    func testRecoveryReportKeepsUnsupportedHardwareVisibleWithItsOriginalLabel() throws {
        var owner = try XCTUnwrap(source().owners?.first)
        let object = try XCTUnwrap(owner.objects?.first)
        owner.objects = [try OwnerObject(importing:object.id,numberID:7,kind:"device",cipher:object.cipher,wrappedKey:object.wrappedKey,masterKey:owner.masterKey)]
        let plan = try OwnerRecoveryPlan(owner:owner)
        owner.objects = []; owner.recoveryArchives = [plan]
        try owner.validate()
        let summary = try XCTUnwrap(OwnerRecoverySummary(owner:owner))
        XCTAssertTrue(summary.needsReview); XCTAssertEqual(summary.restoredObjects,0)
        XCTAssertEqual(summary.completionMessageKey,"ios_recovery_completed_manual_only")
        XCTAssertEqual(summary.manualObjects.map(\.label),["Original long object name"])
        XCTAssertEqual(try owner.recoveryArchives?.last?.sourceOwner().objects?.first?.id,object.id)
    }

    func testEmptyRecoveryDoesNotReportRestoredAccess() throws {
        var owner = try XCTUnwrap(source().owners?.first)
        owner.objects = []; owner.recoveryArchives = [try OwnerRecoveryPlan(owner:owner)]
        let summary = try XCTUnwrap(OwnerRecoverySummary(owner:owner))
        XCTAssertFalse(summary.needsReview)
        XCTAssertEqual(summary.completionMessageKey,"ios_recovery_completed_empty")
    }
    func testPartialRecoveryReportsRemainingOriginalObjects() throws {
        var owner = try XCTUnwrap(source().owners?.first)
        let call = try XCTUnwrap(owner.objects?.first)
        var hardware = try OwnerObject(masterKey:owner.masterKey,label:"Original hardware",kind:"device",registerDevice:true)
        hardware.numberID = 8; hardware.pending = nil
        owner.objects = [call,hardware]
        var plan = try OwnerRecoveryPlan(owner:owner)
        try plan.recordObject(call.id,numberID:101,owner:owner)
        owner.objects = plan.restoredObjects; owner.recoveryArchives = [plan]
        try owner.validate()
        let summary = try XCTUnwrap(OwnerRecoverySummary(owner:owner))
        XCTAssertEqual(summary.restoredObjects,1)
        XCTAssertEqual(summary.manualObjects.map(\.label),["Original hardware"])
        XCTAssertEqual(summary.completionMessageKey,"ios_recovery_completed_review")
    }

    func testUnsupportedOnlyRecoveryKeepsSourceAndDoesNotClaimRestoredAccess() async throws {
        var original = try source()
        var owner = try XCTUnwrap(original.owners?.first)
        let object = try XCTUnwrap(owner.objects?.first)
        owner.objects = [try OwnerObject(importing:object.id,numberID:7,kind:"device",cipher:object.cipher,wrappedKey:object.wrappedKey,masterKey:owner.masterKey)]
        original.owners = [owner]
        let store = RecoveryStateStorage(original), api = RecoveryModelAPI()
        let app = AppModel(storage:store,ownerAPI:api); defer { app.suspend() }
        await app.refreshOwners()
        let completed = await app.ownerRecovery.run(server:owner.server,confirmed:true)
        XCTAssertTrue(completed)
        XCTAssertEqual(api.registrations,1); XCTAssertEqual(api.restores,0)
        let recovered = try XCTUnwrap(store.state.owners?.first)
        let summary = try XCTUnwrap(OwnerRecoverySummary(owner:recovered))
        XCTAssertEqual(summary.restoredObjects,0); XCTAssertEqual(summary.restoredKeys,0)
        XCTAssertEqual(app.ownerRecovery.messages[owner.server],ProductText.string("ios_recovery_completed_manual_only"))
        XCTAssertEqual(try recovered.recoveryArchives?.last?.sourceOwner(),owner)
        XCTAssertEqual(store.state.identity,original.identity)
    }

}
