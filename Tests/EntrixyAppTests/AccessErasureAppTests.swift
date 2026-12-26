import XCTest
import Security
@testable import Entrixy
import EntrixyCore

@MainActor private final class ErasureAppState:StateStorage {
    var state:SavedState
    var fail=false
    init(_ state:SavedState){self.state=state}
    func load() throws -> SavedState?{state}
    func save(_ value:SavedState)throws{if fail{throw URLError(.cannotWriteToFile)};state=value}
}
@MainActor final class AccessErasureAppTests:XCTestCase {
    private func receipt(_ target:AccessErasureTarget,completed:Bool=true)throws->AccessErasureReceipt {
        var r=try AccessErasureReceipt(target:target,preview:.init(scope:target.scope,subjectID:1,expectedPlan:String(repeating:"a",count:64),counts:["user_keys":1]));r.sent=completed
        if completed{r.result=try JSONDecoder().decode(AccessErasureResult.self,from:JSONSerialization.data(withJSONObject:["request_id":r.id,"scope":target.scope.rawValue,"status":"completed","completed_at":Int(Date().timeIntervalSince1970),"counts":["user_keys":1],"website_account_deleted":false,"external_copies_unchanged":true,"offline_controller_access_revoked":false]))}
        return r
    }
    private func eraseTestItem(_ service:String){SecItemDelete([kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:"receipts"] as CFDictionary)}
    func testVaultReadBackAndResetRejectsOldAsyncWriter() async throws {
        let service="entrixy.erasure.test."+UUID().uuidString;defer{eraseTestItem(service)}
        let vault=AccessErasureVault(service:service);XCTAssertTrue(try vault.load().isEmpty)
        let r=try receipt(.init(scope:.device,server:"erasure.invalid",localID:"fixture"),completed:false)
        try vault.save([r]);XCTAssertEqual(try AccessErasureVault(service:service).load().first?.id,r.id)
        try AccessErasureVault.clearForLocalReset(service:service)
        XCTAssertThrowsError(try vault.save([r]))
        XCTAssertTrue(try AccessErasureVault(service:service).load().isEmpty)
    }
    func testResetInvalidatesAnInitiallyEmptyVaultAndConcurrentViewsCannotOverwrite() async throws {
        let service="entrixy.erasure.test."+UUID().uuidString;defer{eraseTestItem(service)}
        let old=AccessErasureVault(service:service);_ = try old.load()
        try AccessErasureVault.clearForLocalReset(service:service)
        let r=try receipt(.init(scope:.device,server:"erasure.invalid",localID:"fixture"),completed:false)
        XCTAssertThrowsError(try old.save([r]))
        let first=AccessErasureVault(service:service),second=AccessErasureVault(service:service)
        _ = try first.load();_ = try second.load();try first.save([r])
        XCTAssertThrowsError(try second.save([]));XCTAssertEqual(try AccessErasureVault(service:service).load().count,1)
    }
    func testGuestCleanupRequiresCompletionAndPreservesSiblingDisplayGroup() async throws {
        let keyA=String(repeating:"a",count:32),keyB=String(repeating:"b",count:32)
        let blob=GuestCrypto.base64URL(Data(repeating:1,count:32))
        let inviteA=try GuestInvite.parse("https://erasure.invalid/key#"+keyA+blob),inviteB=try GuestInvite.parse("https://erasure.invalid/key#"+keyB+blob)
        var a=SavedGuest(invite:inviteA),b=SavedGuest(invite:inviteB)
        a.keyGroup="erasure.invalid:"+String(repeating:"a",count:22);b.keyGroup=a.keyGroup
        let store=ErasureAppState(SavedState(identity:Data(repeating:8,count:32),guests:[a,b])),app=AppModel(storage:store);defer{app.suspend()}
        let target=try AccessErasureTarget(scope:.guest,server:inviteA.server,localID:inviteA.id)
        XCTAssertFalse(app.finishAccessErasureLocally(try receipt(target,completed:false)));XCTAssertEqual(app.guests.count,2)
        XCTAssertTrue(app.finishAccessErasureLocally(try receipt(target)))
        XCTAssertEqual(app.guests.map(\.id),[inviteB.id]);XCTAssertEqual(store.state.guests.map(\.id),[inviteB.id])
    }
    func testOwnerCleanupMatchesRegistrationAndCanRemoveDefaultServerOnlyAfterProof() async throws {
        var owner=try OwnerAccount(server:"entrixy.com"),other=try OwnerAccount(server:"other.invalid")
        owner.credentials=try OwnerCredentials(deviceID:String(repeating:"a",count:32),deviceSecret:String(repeating:"b",count:64));owner.registrationPhase=nil
        other.credentials=try OwnerCredentials(deviceID:String(repeating:"c",count:32),deviceSecret:String(repeating:"d",count:64));other.registrationPhase=nil
        let store=ErasureAppState(SavedState(identity:Data(repeating:8,count:32),guests:[],owners:[owner,other])),app=AppModel(storage:store);defer{app.suspend()}
        let wrong=try AccessErasureTarget(scope:.device,server:"entrixy.com",localID:String(repeating:"f",count:32))
        XCTAssertFalse(app.finishAccessErasureLocally(try receipt(wrong)));XCTAssertEqual(app.owners.count,2)
        let target=try AccessErasureTarget(scope:.device,server:"entrixy.com",localID:owner.credentials!.deviceID)
        XCTAssertTrue(app.finishAccessErasureLocally(try receipt(target)));XCTAssertEqual(app.owners.map(\.server),["other.invalid"])
        XCTAssertEqual(store.state.owners?.map(\.server),["other.invalid"])
    }
}
