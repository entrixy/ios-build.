#if DEBUG && targetEnvironment(simulator)
import Foundation
import EntrixyCore

/// Read-only evidence from the actual UI model and authenticated server snapshots.
/// No visible overlay, credentials, phone data, mocked replies or actuator calls.
@MainActor enum ContactPickerLiveReceipt {
    static let filename = "live-contact-server-receipt.json"
    static let originalLabel = "Entrixy Picker Regression Single"
    static let editedLabel = "Entrixy Picker Regression Edited"
    static var enabled: Bool {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of:"--stage-two"), args.indices.contains(index+1) else { return false }
        return args[index+1] == "empty" && args.contains("--contact-picker-regression")
    }
    struct Report: Codable {
        var kind = "native-contact-server-flow"
        var version = 1
        var runID = UUID().uuidString
        var objectUUID = ""
        var objectID = 0
        var registered = false
        var createdVerified = false
        var editedVerified = false
        var deletedVerified = false
        var journalEntries = 0
        enum CodingKeys: String, CodingKey {
            case kind, version, registered
            case runID = "run_id", objectUUID = "object_uuid", objectID = "object_id"
            case createdVerified = "created_verified", editedVerified = "edited_verified"
            case deletedVerified = "deleted_verified", journalEntries = "journal_entries"
        }
        @MainActor mutating func observe(owners:[OwnerAccount],snapshots:[String:OwnerSnapshot],journalCount:Int) throws {
            journalEntries = max(journalEntries,journalCount)
            guard owners.count == 1, let owner = owners.first, owner.server == "entrixy.com",
                  owner.credentials != nil, let snapshot = snapshots[owner.server] else { return }
            registered = true
            let objects = owner.objects ?? []
            deletedVerified = createdVerified && editedVerified && objects.isEmpty && snapshot.rows.isEmpty
            guard objects.count == 1, let object = objects.first, object.kind == "call",
                  object.pending == nil, object.available == true, object.localPhone == "+12025550125",
                  let number = object.numberID, snapshot.rows.contains(where:{
                      ($0["id"] as? Int) == number && ($0["data_cipher"] as? String) == object.cipher && ($0["type"] as? String) == "call"
                  }) else { return }
            let label = try object.metadata(masterKey:owner.masterKey)["label"] as? String
            if label == ContactPickerLiveReceipt.originalLabel && !createdVerified {
                objectID = number; objectUUID = object.id.uuidString; createdVerified = true
            }
            if createdVerified, objectID == number, objectUUID == object.id.uuidString,
               label == ContactPickerLiveReceipt.editedLabel { editedVerified = true }
        }
    }
    private static var path: URL {
        FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0].appendingPathComponent(filename)
    }
    static func begin() throws {
        guard enabled else { return }
        try write(Report())
    }
    static func observe(owners:[OwnerAccount],snapshots:[String:OwnerSnapshot],journalCount:Int) {
        guard enabled else { return }
        do {
            let data = try Data(contentsOf:path)
            guard data.count <= 16_384 else { return }
            var report = try JSONDecoder().decode(Report.self,from:data)
            try report.observe(owners:owners,snapshots:snapshots,journalCount:journalCount)
            try write(report)
        } catch {
            // A missing/incomplete receipt fails the external mandatory gate.
            // Never manufacture a successful receipt after an observation/write error.
        }
    }
    private static func write(_ report:Report) throws {
        try FileManager.default.createDirectory(at:path.deletingLastPathComponent(),withIntermediateDirectories:true)
        try JSONEncoder().encode(report).write(to:path,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:path.path)
    }
}
#endif
