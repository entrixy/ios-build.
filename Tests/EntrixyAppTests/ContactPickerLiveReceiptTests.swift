import XCTest
import EntrixyCore
@testable import Entrixy

@MainActor final class ContactPickerLiveReceiptTests: XCTestCase {
    private func owner() throws -> OwnerAccount {
        var value = try OwnerAccount(server:"entrixy.com")
        value.credentials = try OwnerCredentials(deviceID:String(repeating:"a",count:32),deviceSecret:String(repeating:"b",count:64))
        value.registrationPhase = nil
        var object = try OwnerObject(masterKey:value.masterKey,label:ContactPickerLiveReceipt.originalLabel,kind:"call",phone:"+12025550125")
        object.numberID = 7; object.pending = nil; object.available = true; object.revision = 1
        value.objects = [object]; return value
    }
    private func snapshot(_ owner:OwnerAccount) throws -> OwnerSnapshot {
        let rows = (owner.objects ?? []).map { ["id":$0.numberID!,"type":$0.kind,"data_cipher":$0.cipher] as [String:Any] }
        return try OwnerSnapshot.decode(JSONSerialization.data(withJSONObject:["numbers":rows,"keys":[]]))
    }
    func testLocalRowsAndStaleSnapshotsCannotProveTheUIRoundTrip() throws {
        var owner = try owner(), receipt = ContactPickerLiveReceipt.Report()
        try receipt.observe(owners:[owner],snapshots:[:],journalCount:0)
        XCTAssertFalse(receipt.registered); XCTAssertFalse(receipt.createdVerified)
        let original = try snapshot(owner)
        try receipt.observe(owners:[owner],snapshots:[owner.server:original],journalCount:0)
        XCTAssertTrue(receipt.createdVerified); XCTAssertFalse(receipt.editedVerified)
        try owner.objects![0].rename(ContactPickerLiveReceipt.editedLabel,masterKey:owner.masterKey)
        owner.objects![0].pending = nil; owner.objects![0].revision = 2
        try receipt.observe(owners:[owner],snapshots:[owner.server:original],journalCount:0)
        XCTAssertFalse(receipt.editedVerified,"Changing a local label is not a server acknowledgement")
        let edited = try snapshot(owner)
        try receipt.observe(owners:[owner],snapshots:[owner.server:edited],journalCount:0)
        XCTAssertTrue(receipt.editedVerified)
        owner.objects = []
        try receipt.observe(owners:[owner],snapshots:[owner.server:edited],journalCount:0)
        XCTAssertFalse(receipt.deletedVerified,"Hiding a local row is not server deletion")
        try receipt.observe(owners:[owner],snapshots:[owner.server:try snapshot(owner)],journalCount:0)
        XCTAssertTrue(receipt.deletedVerified)
        XCTAssertEqual(receipt.objectID,7); XCTAssertEqual(receipt.journalEntries,0)
    }
    func testWrongPhoneCannotCompleteReceiptAndObservedActionsRemainRecorded() throws {
        var owner = try owner(), receipt = ContactPickerLiveReceipt.Report()
        owner.objects![0].localPhone = "+12025550124"
        try receipt.observe(owners:[owner],snapshots:[owner.server:try snapshot(owner)],journalCount:1)
        XCTAssertFalse(receipt.createdVerified)
        owner.objects![0].localPhone = "+12025550125"
        try receipt.observe(owners:[owner],snapshots:[owner.server:try snapshot(owner)],journalCount:0)
        XCTAssertTrue(receipt.createdVerified); XCTAssertEqual(receipt.journalEntries,1)
    }
}
