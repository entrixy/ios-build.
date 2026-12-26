import XCTest
@testable import EntrixyCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@MainActor private final class ErasureMemoryStore:AccessErasureReceiptStorage {
    var values:[AccessErasureReceipt]=[]
    var fail=false
    func load() throws -> [AccessErasureReceipt] {if fail{throw URLError(.cannotWriteToFile)};return values}
    func save(_ receipts:[AccessErasureReceipt]) throws {if fail{throw URLError(.cannotWriteToFile)};values=receipts}
}
@MainActor private final class ErasureTransport:AccessErasureTransport {
    let store:ErasureMemoryStore
    var executions:[String]=[]
    var previews=0,statuses=0
    var failure:Error?
    var afterExecute:(()->Void)?
    var previewValue=AccessErasurePreview(scope:.device,subjectID:1,expectedPlan:String(repeating:"a",count:64),counts:["hosts":1,"user_keys":2],descendants:nil)
    init(_ store:ErasureMemoryStore){self.store=store}
    func result(_ id:String)->AccessErasureResult {.init(requestID:id,scope:previewValue.scope,status:"completed",completedAt:1_798_000_000,counts:previewValue.counts,websiteAccountDeleted:false,externalCopiesUnchanged:true,offlineControllerAccessRevoked:false)}
    func preview(_ authorization:AccessErasureAuthorization) async throws -> AccessErasurePreview {previews+=1;return previewValue}
    func execute(_ authorization:AccessErasureAuthorization,receipt:AccessErasureReceipt,cascadeConfirmed:Bool) async throws -> AccessErasureResult {
        XCTAssertTrue(store.values.contains(where:{$0.id==receipt.id&&$0.sent&&$0.token==receipt.token}))
        executions.append(receipt.id);if let failure{throw failure};afterExecute?();return result(receipt.id)
    }
    func status(_ receipt:AccessErasureReceipt) async throws -> AccessErasureResult {statuses+=1;if let failure{throw failure};return result(receipt.id)}
}
@MainActor final class AccessErasureTests:XCTestCase {
    private func authorization(_ server:String="erasure.invalid") throws -> AccessErasureAuthorization {
        .device(server:server,credentials:try OwnerCredentials(deviceID:String(repeating:"a",count:32),deviceSecret:String(repeating:"b",count:64)),fingerprint:String(repeating:"c",count:64))
    }
    func testProtectedReceiptAndSentPrecedeHTTPAndCompletedIsDurable() async throws {
        let store=ErasureMemoryStore(),transport=ErasureTransport(store),ops=try AccessErasureOperations(storage:store,transport:transport)
        let auth=try authorization(),receipt=try await ops.prepare(auth)
        XCTAssertEqual(store.values.first?.id,receipt.id);XCTAssertFalse(receipt.sent)
        let result=try await ops.execute(receipt.id,authorization:auth,confirmation:"DELETE",cascadeConfirmed:true)
        XCTAssertEqual(result.status,"completed");XCTAssertEqual(store.values.first?.result,result)
        _ = try await ops.execute(receipt.id,authorization:auth,confirmation:"DELETE",cascadeConfirmed:true)
        XCTAssertEqual(transport.executions,[receipt.id])
    }
    func testStorageFailureSendsNoDestructiveRequest() async throws {
        let store=ErasureMemoryStore(),transport=ErasureTransport(store),ops=try AccessErasureOperations(storage:store,transport:transport)
        let auth=try authorization(),receipt=try await ops.prepare(auth);store.fail=true
        do {_ = try await ops.execute(receipt.id,authorization:auth,confirmation:"DELETE",cascadeConfirmed:true);XCTFail()}catch{}
        XCTAssertTrue(transport.executions.isEmpty);XCTAssertFalse(ops.receipts[0].sent)
    }
    func testUncertainResponseReusesSameReceiptAfterRelaunch() async throws {
        let store=ErasureMemoryStore(),transport=ErasureTransport(store),ops=try AccessErasureOperations(storage:store,transport:transport)
        let auth=try authorization(),receipt=try await ops.prepare(auth);transport.failure=URLError(.timedOut)
        do {_ = try await ops.execute(receipt.id,authorization:auth,confirmation:"DELETE",cascadeConfirmed:true);XCTFail()}catch{}
        XCTAssertTrue(store.values[0].sent);XCTAssertNil(store.values[0].result)
        let reopened=try AccessErasureOperations(storage:store,transport:transport)
        let same=try await reopened.prepare(auth);XCTAssertEqual(same.id,receipt.id);XCTAssertEqual(same.token,receipt.token);XCTAssertEqual(transport.previews,1)
        transport.failure=nil
        _ = try await reopened.execute(same.id,authorization:auth,confirmation:"DELETE",cascadeConfirmed:true)
        XCTAssertEqual(transport.executions,[receipt.id,receipt.id])
    }
    func testReceiptStatusDoesNotNeedDeletedOwnerCredentials() async throws {
        let store=ErasureMemoryStore(),transport=ErasureTransport(store),ops=try AccessErasureOperations(storage:store,transport:transport)
        let auth=try authorization(),receipt=try await ops.prepare(auth);transport.failure=URLError(.networkConnectionLost)
        do {_ = try await ops.execute(receipt.id,authorization:auth,confirmation:"DELETE",cascadeConfirmed:true)}catch{}
        transport.failure=nil
        let reopened=try AccessErasureOperations(storage:store,transport:transport)
        _ = try await reopened.check(receipt.id)
        XCTAssertEqual(transport.executions.count,1);XCTAssertEqual(transport.statuses,1);XCTAssertNotNil(store.values[0].result)
    }
    func testConfirmedResultStorageFailureRemainsRecoverableWithoutAnotherDelete() async throws {
        let store=ErasureMemoryStore(),transport=ErasureTransport(store),ops=try AccessErasureOperations(storage:store,transport:transport)
        let auth=try authorization(),receipt=try await ops.prepare(auth)
        transport.afterExecute={store.fail=true}
        do{_ = try await ops.execute(receipt.id,authorization:auth,confirmation:"DELETE",cascadeConfirmed:true);XCTFail()}catch{}
        XCTAssertTrue(ops.receipts[0].sent);XCTAssertNil(ops.receipts[0].result)
        store.fail=false;transport.afterExecute=nil
        let reopened=try AccessErasureOperations(storage:store,transport:transport)
        _ = try await reopened.check(receipt.id)
        XCTAssertEqual(transport.executions.count,1);XCTAssertEqual(transport.statuses,1);XCTAssertNotNil(store.values[0].result)
    }
    func testNoSilentIdentityOrReceiptReplacementOnReadFailure() async throws {
        let store=ErasureMemoryStore();store.fail=true
        XCTAssertThrowsError(try AccessErasureOperations(storage:store,transport:ErasureTransport(store)))
        XCTAssertTrue(store.values.isEmpty)
    }
    func testAnotherServerOrMissingCascadeCannotSubmit() async throws {
        let store=ErasureMemoryStore(),transport=ErasureTransport(store),ops=try AccessErasureOperations(storage:store,transport:transport)
        let auth=try authorization(),receipt=try await ops.prepare(auth)
        do {_ = try await ops.execute(receipt.id,authorization:authorization("other.invalid"),confirmation:"DELETE",cascadeConfirmed:true);XCTFail()}catch{}
        do {_ = try await ops.execute(receipt.id,authorization:auth,confirmation:"DELETE",cascadeConfirmed:false);XCTFail()}catch{}
        XCTAssertTrue(transport.executions.isEmpty);XCTAssertFalse(store.values[0].sent)
    }
    func testChangedPlanNeedsNewPreviewAndNoSuccessIsInvented() async throws {
        let store=ErasureMemoryStore(),transport=ErasureTransport(store),ops=try AccessErasureOperations(storage:store,transport:transport)
        let auth=try authorization(),receipt=try await ops.prepare(auth);transport.failure=AccessErasureFailure.server(409,"erasure_plan_changed")
        do {_ = try await ops.execute(receipt.id,authorization:auth,confirmation:"DELETE",cascadeConfirmed:true);XCTFail()}catch{}
        XCTAssertFalse(store.values[0].sent);XCTAssertNil(store.values[0].result)
        transport.failure=nil;transport.previewValue = .init(scope:.device,subjectID:1,expectedPlan:String(repeating:"b",count:64),counts:["hosts":1])
        let newer=try await ops.prepare(auth);XCTAssertNotEqual(newer.id,receipt.id);XCTAssertEqual(transport.previews,2)
    }
    func testGuestPreviewCannotIncludeOwnerObjectsAndReceiptContainsNoPassword() async throws {
        let store=ErasureMemoryStore(),transport=ErasureTransport(store),ops=try AccessErasureOperations(storage:store,transport:transport)
        let auth=try authorization(),receipt=try await ops.prepare(auth)
        let data=String(decoding:try JSONEncoder().encode(receipt),as:UTF8.self)
        XCTAssertFalse(data.contains(String(repeating:"b",count:64)));XCTAssertFalse(data.contains("device_secret"))
        XCTAssertThrowsError(try AccessErasurePreview(scope:.guest,subjectID:1,expectedPlan:String(repeating:"a",count:64),counts:["numbers":1]).validate())
    }
}
