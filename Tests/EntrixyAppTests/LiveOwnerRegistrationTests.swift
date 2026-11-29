import XCTest
import EntrixyCore
@testable import Entrixy

private final class LiveRegistrationStorage: StateStorage {
    var state: SavedState
    init(_ state: SavedState) { self.state = state }
    func load() throws -> SavedState? { state }
    func save(_ state: SavedState) throws { self.state = state }
}

/// Real HTTPS and production routing, no calls, notifications or controller
/// commands. The only object is a disposable encrypted test phone entry.
@MainActor final class LiveOwnerRegistrationTests: XCTestCase {
    func testRealServerResumesTheSameRegistrationAndCreatesThenDeletesATestObject() async throws {
        let router = ServerPrivacyRouter(); defer { router.stop(); ServerSessionPolicy.shared.install({ _ in }) }
        router.update(restricted:false,cellularAuthorized:false)
        let started = await router.start(); XCTAssertTrue(started)
        let api = OwnerAPI()
        let supported = try await api.supportsResumableRegistration(server:"entrixy.com")
        XCTAssertTrue(supported)
        var owner = try OwnerAccount(server:"entrixy.com")
        try owner.prepareResumableRegistration()
        let reservation = try XCTUnwrap(owner.registrationReservation)
        try owner.markRegistrationSent()
        // Receive a real response, deliberately leave only the pre-send state
        // in storage, then reconstruct the app as after a lost reply/relaunch.
        let first = try await api.register(server:owner.server,accessCode:"",accountToken:nil,reservation:reservation)
        XCTAssertEqual(first,reservation)
        let storage = LiveRegistrationStorage(SavedState(identity:Data(repeating:93,count:32),guests:[],owners:[owner]))
        let model = AppModel(storage:storage,ownerAPI:api); defer { model.suspend() }
        let resumed = await model.ensureOwnerAccess(server:owner.server)
        XCTAssertTrue(resumed)
        XCTAssertEqual(storage.state.owners?.first?.credentials,first)
        XCTAssertEqual(storage.state.owners?.first?.masterKey,owner.masterKey)
        XCTAssertEqual(storage.state.identity,Data(repeating:93,count:32))
        let created = await model.createOwnerObject(server:owner.server,label:"iOS registration regression",kind:"call",phone:"+12025550123",url:"",secret:"",claimCode:"")
        XCTAssertTrue(created)
        let object = try XCTUnwrap(model.owners.first?.objects?.first)
        XCTAssertNotNil(object.numberID)
        XCTAssertEqual(try object.metadata(masterKey:owner.masterKey)["label"] as? String,"iOS registration regression")
        await model.deleteOwnerObject(server:owner.server,objectID:object.id)
        XCTAssertTrue(model.owners.first?.objects?.isEmpty == true)
    }
}
