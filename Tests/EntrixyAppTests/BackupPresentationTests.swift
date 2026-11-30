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
        // SwiftUI clears isPresented before invoking its completion callback.
        flow.exporting = false; flow.cancel()
        XCTAssertEqual(try Data(contentsOf:firstFile),firstBytes)
        XCTAssertEqual(flow.exportDocument?.bytes,firstBytes)
        flow.didExport(.failure(NSError(domain:NSCocoaErrorDomain,code:NSUserCancelledError)),sessionID:firstID)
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
        flow.exporting = false
        flow.didExport(.failure(NSError(domain:NSCocoaErrorDomain,code:NSUserCancelledError)),sessionID:secondID)
        XCTAssertNil(flow.exportDocument); XCTAssertNil(manager.exportData)
        XCTAssertNil(flow.exportFileURL); XCTAssertFalse(FileManager.default.fileExists(atPath:secondFile.path))
        XCTAssertEqual(UserDefaults.standard.double(forKey:"entrixy.backup.at"),date)
        XCTAssertEqual(storage.state?.identity,original); XCTAssertEqual(storage.writes,before)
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
