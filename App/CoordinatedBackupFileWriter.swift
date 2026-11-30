import Foundation

enum CoordinatedBackupFileError: Error { case replacementRequired }
enum CoordinatedBackupFileWriter {
    static func write(_ data:Data,to directory:URL,filename:String,replacing:Bool) throws -> URL {
        guard directory.isFileURL, !filename.isEmpty, filename != ".", filename != "..",
              filename.utf8.count <= 240, !filename.contains("/"), !filename.contains("\\"),
              !filename.contains(":"), !filename.contains("\0") else {
            throw NSError(domain:NSCocoaErrorDomain,code:NSFileWriteInvalidFileNameError)
        }
        let scoped = directory.startAccessingSecurityScopedResource()
        let own = directory.resolvingSymlinksInPath().path.hasPrefix(URL(fileURLWithPath:NSHomeDirectory()).resolvingSymlinksInPath().path + "/")
        guard scoped || own else { throw NSError(domain:NSCocoaErrorDomain,code:NSFileWriteNoPermissionError) }
        defer { if scoped { directory.stopAccessingSecurityScopedResource() } }
        guard try directory.resourceValues(forKeys:[.isDirectoryKey]).isDirectory == true else {
            throw NSError(domain:NSCocoaErrorDomain,code:NSFileWriteInvalidFileNameError)
        }
        let destination = directory.appendingPathComponent(filename,isDirectory:false)
        var coordinationError:NSError?, result:Result<URL,Error>?
        let options:NSFileCoordinator.WritingOptions = replacing ? .forReplacing : []
        NSFileCoordinator().coordinate(writingItemAt:destination,options:options,error:&coordinationError) { target in
            do {
                try Task.checkCancellation()
                var isDirectory:ObjCBool = false
                let exists = FileManager.default.fileExists(atPath:target.path,isDirectory:&isDirectory)
                guard !isDirectory.boolValue else { throw NSError(domain:NSCocoaErrorDomain,code:NSFileWriteFileExistsError) }
                if exists && !replacing { throw CoordinatedBackupFileError.replacementRequired }
                if replacing {
                    try data.write(to:target,options:.atomic)
                } else {
                    // A same-directory move refuses an intervening destination;
                    // do not use atomic's implicit overwrite without consent.
                    let staging = target.deletingLastPathComponent().appendingPathComponent(".entrixy-write-" + UUID().uuidString)
                    defer { try? FileManager.default.removeItem(at:staging) }
                    try data.write(to:staging,options:.atomic)
                    try Task.checkCancellation()
                    try FileManager.default.moveItem(at:staging,to:target)
                }
                result = .success(target)
            } catch { result = .failure(error) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw NSError(domain:NSCocoaErrorDomain,code:NSFileWriteUnknownError) }
        return try result.get()
    }
}
