import XCTest
@testable import Entrixy

final class CoordinatedBackupFileWriterTests: XCTestCase {
    func testNewFileAndExplicitReplacementLeaveNoStagingFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:folder) }
        let original = Data("original synthetic bytes".utf8), replacement = Data("new synthetic bytes".utf8)
        let file = try CoordinatedBackupFileWriter.write(original,to:folder,filename:"fixture.eib",replacing:false)
        XCTAssertEqual(try Data(contentsOf:file),original)
        XCTAssertThrowsError(try CoordinatedBackupFileWriter.write(replacement,to:folder,filename:"fixture.eib",replacing:false)) { error in
            guard case CoordinatedBackupFileError.replacementRequired = error else { return XCTFail("Expected explicit replacement consent, got \(error)") }
        }
        XCTAssertEqual(try Data(contentsOf:file),original)
        XCTAssertEqual(try CoordinatedBackupFileWriter.write(replacement,to:folder,filename:"fixture.eib",replacing:true),file)
        XCTAssertEqual(try Data(contentsOf:file),replacement)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:folder.path),["fixture.eib"])
        XCTAssertThrowsError(try CoordinatedBackupFileWriter.write(replacement,to:folder,filename:"../outside.eib",replacing:true))
        let directoryCollision = folder.appendingPathComponent("directory.eib",isDirectory:true)
        try FileManager.default.createDirectory(at:directoryCollision,withIntermediateDirectories:false)
        XCTAssertThrowsError(try CoordinatedBackupFileWriter.write(replacement,to:folder,filename:"directory.eib",replacing:true))
        XCTAssertTrue(FileManager.default.fileExists(atPath:directoryCollision.path))
    }
    func testCancelledCoordinatedReplacementKeepsExistingArchive() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:folder) }
        let file = folder.appendingPathComponent("fixture.eib"), original = Data("existing synthetic backup".utf8)
        try original.write(to:file)
        let gate = DispatchSemaphore(value:0)
        let task = Task.detached {
            gate.wait()
            return try CoordinatedBackupFileWriter.write(Data("replacement".utf8),to:folder,filename:"fixture.eib",replacing:true)
        }
        task.cancel(); gate.signal()
        do { _ = try await task.value; XCTFail("A cancelled write must not replace the archive") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(try Data(contentsOf:file),original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:folder.path),["fixture.eib"])
    }
}
