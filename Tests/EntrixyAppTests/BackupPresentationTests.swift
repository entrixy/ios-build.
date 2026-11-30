import XCTest
import UIKit
import UniformTypeIdentifiers
import EntrixyCore
@testable import Entrixy

private final class PresentationStorage: StateStorage {
    var state: SavedState?
    var writes = 0
    init() throws { state = SavedState(identity:Data(repeating:17,count:32),guests:[],owners:[try OwnerAccount(server:"fixture.invalid")]) }
    func load() throws -> SavedState? { state }
    func save(_ state: SavedState) throws { writes += 1; self.state = state }
}
private struct PresentationOwnerAPI: OwnerTransport {
    func register(server: String,accessCode: String) async throws -> OwnerCredentials { XCTFail("Backup presentation must not register an owner"); throw BackupFailure.noAccess }
    func sync(server: String,credentials: OwnerCredentials,fingerprint: String) async throws -> Data { XCTFail("Export never contacts a server"); throw BackupFailure.noAccess }
}

@MainActor final class BackupPresentationTests: XCTestCase {
    func testCancelledPasswordAndFileExportDoNotChangeKeysOrMarkBackupSaved() async throws {
        let storage = try PresentationStorage(), app = AppModel(storage:storage,ownerAPI:PresentationOwnerAPI())
        defer { app.suspend() }
        let manager = BackupManager(app:app,refreshAfterRestore:false), flow = BackupPresentation(app:app,manager:manager)
        let original = storage.state!.identity, before = storage.writes
        let date = UserDefaults.standard.double(forKey:"entrixy.backup.at")
        flow.beginExport(); flow.password = "example-password"; flow.repeated = "example-password"
        flow.cancel()
        XCTAssertNil(flow.prompt); XCTAssertTrue(flow.password.isEmpty); XCTAssertEqual(storage.writes,before)
        flow.beginExport(); flow.password = "example-password"; flow.repeated = "example-password"
        await flow.prepareExport(send:false)
        XCTAssertTrue(flow.exporting); XCTAssertNotNil(manager.exportData)
        let firstID = flow.exportSessionID
        let firstBytes = try XCTUnwrap(flow.exportDocument?.bytes)
        let firstFile = try XCTUnwrap(flow.exportFileURL)
        XCTAssertEqual(try Data(contentsOf:firstFile),firstBytes)
        flow.password = "duplicate-password"; flow.repeated = flow.password
        await flow.prepareExport(send:false)
        XCTAssertEqual(flow.exportFileURL,firstFile)
        XCTAssertEqual(try Data(contentsOf:firstFile),firstBytes)
        flow.password = ""; flow.repeated = ""
        flow.removeSharedFile() // A dismissal without an active share must not clear a Files export.
        XCTAssertEqual(manager.exportData,firstBytes)
        XCTAssertEqual(flow.exportDocument?.bytes,firstBytes)
        XCTAssertTrue(flow.password.isEmpty); XCTAssertTrue(flow.repeated.isEmpty)
        // Cancelling the folder picker is not a completed file write.
        flow.exporting = false
        await flow.chooseExportFolder(.failure(NSError(domain:NSCocoaErrorDomain,code:NSUserCancelledError)),sessionID:firstID)
        XCTAssertEqual(UserDefaults.standard.double(forKey:"entrixy.backup.at"),date)
        XCTAssertNil(manager.exportData); XCTAssertNil(flow.exportDocument)
        XCTAssertNil(flow.exportFileURL); XCTAssertFalse(FileManager.default.fileExists(atPath:firstFile.path))
        XCTAssertEqual(storage.state?.identity,original); XCTAssertEqual(storage.writes,before)
        flow.beginExport(); flow.password = "second-password"; flow.repeated = "second-password"
        await flow.prepareExport(send:false)
        let secondID = flow.exportSessionID
        XCTAssertNotEqual(firstID,secondID)
        let secondBytes = try XCTUnwrap(flow.exportDocument?.bytes)
        let secondFile = try XCTUnwrap(flow.exportFileURL)
        XCTAssertNotEqual(firstFile,secondFile)
        XCTAssertEqual(firstFile.lastPathComponent,secondFile.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf:secondFile),secondBytes)
        XCTAssertNotEqual(firstBytes,secondBytes)
        XCTAssertNoThrow(try BackupEnvelope.open(secondBytes,password:"second-password"))
        XCTAssertThrowsError(try BackupEnvelope.open(secondBytes,password:"example-password"))
        flow.didExport(.failure(NSError(domain:NSCocoaErrorDomain,code:NSUserCancelledError)),sessionID:firstID)
        XCTAssertEqual(flow.exportDocument?.bytes,secondBytes)
        XCTAssertEqual(try Data(contentsOf:secondFile),secondBytes)
        // Background/lock cancellation releases only our prepared snapshot;
        // a late successful callback cannot mark a cancelled backup saved.
        flow.cancel()
        flow.didExport(.success(secondFile),sessionID:secondID)
        XCTAssertNil(flow.exportDocument); XCTAssertNil(manager.exportData)
        XCTAssertNil(flow.exportFileURL); XCTAssertFalse(FileManager.default.fileExists(atPath:secondFile.path))
        XCTAssertEqual(UserDefaults.standard.double(forKey:"entrixy.backup.at"),date)
        XCTAssertEqual(storage.state?.identity,original); XCTAssertEqual(storage.writes,before)
    }
    func testFolderReplacementRequiresConsentAndCancelledReplacementPreservesOriginalFile() async throws {
        let storage = try PresentationStorage(), app = AppModel(storage:storage,ownerAPI:PresentationOwnerAPI())
        defer { app.suspend() }
        let manager = BackupManager(app:app,refreshAfterRestore:false), flow = BackupPresentation(app:app,manager:manager)
        let original = storage.state!.identity, writes = storage.writes
        let date = UserDefaults.standard.object(forKey:"entrixy.backup.at")
        let material = UserDefaults.standard.object(forKey:"entrixy.backup.material")
        defer {
            UserDefaults.standard.set(date,forKey:"entrixy.backup.at")
            UserDefaults.standard.set(material,forKey:"entrixy.backup.material")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:folder) }
        let destination = folder.appendingPathComponent("chosen.eib"), old = Data("existing synthetic archive".utf8)
        try old.write(to:destination)
        flow.beginExport(); flow.filename = "chosen"; flow.password = "correct-password"; flow.repeated = flow.password
        await flow.prepareExport(send:false)
        let firstID = flow.exportSessionID
        await flow.chooseExportFolder(.success(folder),sessionID:firstID)
        XCTAssertEqual(flow.prompt,.replace)
        XCTAssertEqual(try Data(contentsOf:destination),old)
        XCTAssertEqual(UserDefaults.standard.object(forKey:"entrixy.backup.at") as? Double,date as? Double)
        flow.cancel()
        XCTAssertEqual(try Data(contentsOf:destination),old)
        await flow.chooseExportFolder(.success(folder),sessionID:firstID)
        XCTAssertNil(flow.prompt)
        flow.beginExport(); flow.filename = "chosen.eib"; flow.password = "second-password"; flow.repeated = flow.password
        await flow.prepareExport(send:false)
        let payload = try XCTUnwrap(flow.exportDocument?.bytes)
        await flow.chooseExportFolder(.success(folder),sessionID:flow.exportSessionID)
        XCTAssertEqual(flow.prompt,.replace)
        XCTAssertEqual(try Data(contentsOf:destination),old)
        await flow.writeExport(replacing:true)
        XCTAssertEqual(flow.prompt,.result)
        XCTAssertEqual(try Data(contentsOf:destination),payload)
        XCTAssertNoThrow(try BackupEnvelope.open(Data(contentsOf:destination),password:"second-password"))
        XCTAssertThrowsError(try BackupEnvelope.open(Data(contentsOf:destination),password:"correct-password"))
        XCTAssertNotNil(UserDefaults.standard.object(forKey:"entrixy.backup.at"))
        XCTAssertNil(flow.exportDocument); XCTAssertNil(manager.exportData)
        XCTAssertEqual(storage.state?.identity,original); XCTAssertEqual(storage.writes,writes)
    }
    func testInvalidNameCannotCreateExportAndInvalidDestinationCannotMarkItSaved() async throws {
        let storage = try PresentationStorage(), app = AppModel(storage:storage,ownerAPI:PresentationOwnerAPI())
        defer { app.suspend() }
        let manager = BackupManager(app:app,refreshAfterRestore:false), flow = BackupPresentation(app:app,manager:manager)
        let stamp = UserDefaults.standard.object(forKey:"entrixy.backup.at") as? Double
        flow.beginExport(); flow.password = "correct-password"; flow.repeated = flow.password
        for invalid in ["", "..", "bad/name", "bad\\name", "bad:name", String(repeating:"я",count:121)] {
            flow.filename = invalid
            XCTAssertFalse(flow.validFilename)
            await flow.prepareExport(send:false)
            XCTAssertFalse(flow.exporting); XCTAssertNil(flow.exportDocument)
        }
        flow.filename = "chosen.eib"
        await flow.prepareExport(send:false)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let old = Data("not a directory".utf8); try old.write(to:file)
        defer { try? FileManager.default.removeItem(at:file) }
        await flow.chooseExportFolder(.success(file),sessionID:flow.exportSessionID)
        XCTAssertEqual(flow.prompt,.result)
        XCTAssertNotEqual(flow.feedback,ProductText.string("backup_done"))
        XCTAssertEqual(try Data(contentsOf:file),old)
        XCTAssertEqual(UserDefaults.standard.object(forKey:"entrixy.backup.at") as? Double,stamp)
    }
    func testFileReaderRejectsOversizedProviderFilesBeforeTheyCanBecomeRestorePlans() throws {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes:[.data],asCopy:true)
        var results:[Result<URL,Error>] = []
        let delegate = BackupImportPicker.Coordinator { results.append($0) }
        let selected = FileManager.default.temporaryDirectory.appendingPathComponent("synthetic.eib")
        delegate.documentPicker(picker,didPickDocumentsAt:[selected])
        delegate.documentPickerWasCancelled(picker)
        XCTAssertEqual(results.count,1,"A late dismissal must not turn a successful import into cancellation")
        XCTAssertEqual(try results.first?.get(),selected)
        var cancellation:Error?
        let cancelled = BackupImportPicker.Coordinator { if case .failure(let error) = $0 { cancellation = error } }
        cancelled.documentPickerWasCancelled(picker)
        cancelled.documentPicker(picker,didPickDocumentsAt:[selected])
        XCTAssertEqual((cancellation as NSError?)?.code,NSUserCancelledError)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".ekb")
        defer { try? FileManager.default.removeItem(at:url) }
        try Data("public fixture".utf8).write(to:url)
        XCTAssertEqual(try BackupPresentation.readFile(url),Data("public fixture".utf8))
        let handle = try FileHandle(forWritingTo:url)
        try handle.truncate(atOffset:UInt64(BackupEnvelope.maxPayloadSize + 59)); try handle.close()
        XCTAssertThrowsError(try BackupPresentation.readFile(url))
    }
}
