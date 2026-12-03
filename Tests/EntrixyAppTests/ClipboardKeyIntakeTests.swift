import XCTest
import EntrixyCore
@testable import Entrixy

private final class ClipboardState: StateStorage {
    var state:SavedState
    init(_ guests:[SavedGuest] = [],owners:[OwnerAccount] = []) {
        state = SavedState(identity:Data(repeating:46,count:32),guests:guests,owners:owners)
    }
    func load() throws -> SavedState? { state }
    func save(_ value:SavedState) throws { state = value }
}
@MainActor private final class ClipboardReader: KeyClipboardReading {
    var changeCount = 1
    var isActive = true
    var matches = true
    var value:String?
    var detections = 0
    var reads = 0
    var duringDetection:(() -> Void)?
    var duringRead:(() -> Void)?
    init(_ value:String?) { self.value = value }
    func containsURL() async -> Bool { detections += 1; duringDetection?(); return matches }
    func readString() -> String? { reads += 1; duringRead?(); return value }
}
@MainActor final class ClipboardKeyIntakeTests: XCTestCase {
    private var link:String { "https://example.invalid/key#AAECAwQFBgcICQoLDA0ODxAREhMUFRYX" + String(repeating:"A",count:43) }
    private func preferences() -> UserDefaults { UserDefaults(suiteName:"clipboard-test-"+UUID().uuidString)! }
    func testCopiedWebsiteKeyPreparesExistingFormOnceWithoutBindingOrChangingIdentity() async throws {
        let store = ClipboardState(),app = AppModel(storage:store)
        defer { app.suspend() }
        let reader = ClipboardReader(link),intake = ClipboardKeyIntake(reader:reader,defaults:preferences())
        let found = await intake.detect(in:app)
        XCTAssertEqual(found,link)
        let again = await intake.detect(in:app); XCTAssertNil(again)
        reader.changeCount += 1
        let copiedAgain = await intake.detect(in:app); XCTAssertNil(copiedAgain)
        XCTAssertTrue(app.guests.isEmpty); XCTAssertTrue(app.journal.isEmpty)
        XCTAssertEqual(store.state.identity,Data(repeating:46,count:32))
    }
    func testInactiveBackgroundAndBusyRestoreCannotReadClipboard() async throws {
        let app = AppModel(storage:ClipboardState()); defer { app.suspend() }
        let reader = ClipboardReader(link),intake = ClipboardKeyIntake(reader:reader,defaults:preferences())
        reader.isActive = false
        let inactive = await intake.detect(in:app); XCTAssertNil(inactive)
        reader.isActive = true
        try app.beginBackupRestore()
        let busy = await intake.detect(in:app); XCTAssertNil(busy)
        app.endBackupRestore(refresh:false); app.suspend()
        let background = await intake.detect(in:app); XCTAssertNil(background)
        XCTAssertEqual(reader.detections,0); XCTAssertEqual(reader.reads,0)
    }
    func testNonURLNotesAreDetectedWithoutReadingTheirContents() async throws {
        let app = AppModel(storage:ClipboardState()); defer { app.suspend() }
        let reader = ClipboardReader("private note"); reader.matches = false
        let found = await ClipboardKeyIntake(reader:reader,defaults:preferences()).detect(in:app)
        XCTAssertNil(found); XCTAssertEqual(reader.detections,1); XCTAssertEqual(reader.reads,0)
    }
    func testAlreadyInstalledAndLocallyDeletedKeysAreNotOfferedAgain() async throws {
        let invite = try GuestInvite.parse(link),defaults = preferences()
        let app = AppModel(storage:ClipboardState([SavedGuest(invite:invite)])); defer { app.suspend() }
        let known = await ClipboardKeyIntake(reader:ClipboardReader(link),defaults:defaults).detect(in:app)
        XCTAssertNil(known)
        ClipboardKeyIntake.ignore(invite,defaults:defaults)
        let fresh = AppModel(storage:ClipboardState()); defer { fresh.suspend() }
        let deleted = await ClipboardKeyIntake(reader:ClipboardReader(link),defaults:defaults).detect(in:fresh)
        XCTAssertNil(deleted)
        let tags = defaults.stringArray(forKey:"entrixy.clipboard.processed-key-tags") ?? []
        XCTAssertEqual(tags,[ClipboardKeyIntake.tag(invite)])
        XCTAssertFalse(tags.joined().contains(invite.userKey))
    }
    func testOwnerIssuedKeyIsNotImportedAsAGuestOrExposedInPreferences() async throws {
        var owner = try OwnerAccount(server:"example.invalid")
        var object = try OwnerObject(masterKey:owner.masterKey,label:"Fixture",kind:"call",phone:"+12025550123")
        object.numberID = 7; object.pending = nil; object.available = true; owner.objects = [object]
        var key = try OwnerIssuedKey(owner:owner,label:"Guest",numberIDs:[7],welcome:"",nativeOnly:false,confirmation:false)
        key.keyID = 17; key.pending = nil; key.state = .active; owner.issuedKeys = [key]
        let url = try key.link(server:owner.server,masterKey:owner.masterKey).absoluteString
        let app = AppModel(storage:ClipboardState(owners:[owner])); defer { app.suspend() }
        let defaults = preferences()
        let found = await ClipboardKeyIntake(reader:ClipboardReader(url),defaults:defaults).detect(in:app)
        XCTAssertNil(found); XCTAssertTrue(app.guests.isEmpty)
        XCTAssertEqual(defaults.stringArray(forKey:"entrixy.clipboard.processed-key-tags")?.count,1)
    }
    func testClipboardChangeDuringDetectionDoesNotReadOrOpenTheWrongValue() async throws {
        let app = AppModel(storage:ClipboardState()); defer { app.suspend() }
        let reader = ClipboardReader(link),intake = ClipboardKeyIntake(reader:reader,defaults:preferences())
        reader.duringDetection = { reader.changeCount += 1; reader.value = "https://example.invalid/not-a-key" }
        let changed = await intake.detect(in:app)
        XCTAssertNil(changed); XCTAssertEqual(reader.reads,0)
    }
    func testPermissionFocusTransitionRetainsOnePendingKeyWithoutReadingTwice() async throws {
        let app = AppModel(storage:ClipboardState()); defer { app.suspend() }
        let reader = ClipboardReader(link),intake = ClipboardKeyIntake(reader:reader,defaults:preferences())
        reader.duringRead = { reader.isActive = false }
        let interrupted = await intake.detect(in:app); XCTAssertNil(interrupted)
        reader.isActive = true; reader.duringRead = nil
        let found = await intake.detect(in:app)
        XCTAssertEqual(found,link); XCTAssertEqual(reader.reads,1)
    }
}
