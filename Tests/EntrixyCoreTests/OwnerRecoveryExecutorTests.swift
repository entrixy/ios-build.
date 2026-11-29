import XCTest
@testable import EntrixyCore

@MainActor private final class RecoveryAPI: OwnerTransport {
    var known = false
    var supports = true
    var initialError: Error?
    var beforeSync: (() -> Void)?
    var lose = Set<String>()
    var registrations = 0
    var requests: [(String,Data)] = []
    var rows: [[String:Any]] = [], keys: [[String:Any]] = []
    var beforeMutation: ((String) throws -> Void)?
    func supportsOwnerRecovery(server: String) async throws -> Bool { supports }
    func supportsResumableRegistration(server: String) async throws -> Bool { true }
    func register(server: String,accessCode: String) async throws -> OwnerCredentials { XCTFail("Recovery must reserve the original credentials"); throw OwnerRecoveryExecutor.Failure.invalidResponse }
    func register(server: String,accessCode: String,accountToken: String?,reservation: OwnerCredentials) async throws -> OwnerCredentials {
        try beforeMutation?("registration"); registrations += 1; known = true
        if lose.remove("registration") != nil { throw URLError(.networkConnectionLost) }
        return reservation
    }
    func sync(server: String,credentials: OwnerCredentials,fingerprint: String) async throws -> Data {
        beforeSync?()
        if let initialError { throw initialError }
        guard known else { throw OwnerAPI.Failure(status:401,code:"auth") }
        return try JSONSerialization.data(withJSONObject:["numbers":rows,"keys":keys])
    }
    func restoreOwnerStep(server: String,credentials: OwnerCredentials,fingerprint: String,body: Data) async throws -> Data {
        let value = try JSONSerialization.jsonObject(with:body) as! [String:Any]
        let step = value["step"] as! String
        try beforeMutation?(step); requests.append((step,body))
        let id: Int
        if step == "object" {
            if let existing = rows.first(where:{ $0["data_cipher"] as? String == value["data_cipher"] as? String }) { id = existing["id"] as! Int }
            else { id = 101 + rows.count; rows.append(["id":id,"type":value["type"]!,"data_cipher":value["data_cipher"]!]) }
        } else {
            if let existing = keys.first(where:{ $0["key_hash"] as? String == value["key_hash"] as? String }) { id = existing["id"] as! Int }
            else {
                id = 201 + keys.count
                keys.append(["id":id,"key_hash":value["key_hash"]!,"enabled":1,"mode":value["initial_mode"]!,"sign_pub":value["sign_pub"]!,"bundle_cipher":value["bundle_cipher"]!,"number_ids":value["number_ids"]!,"objects":value["objects"]!])
            }
        }
        if lose.remove(step) != nil { throw URLError(.networkConnectionLost) }
        return try JSONSerialization.data(withJSONObject:["id":id])
    }
    func mutate(server: String,credentials: OwnerCredentials,fingerprint: String,operation: OwnerOperation,body: Data) async throws -> Data {
        XCTFail("Recovery must never call ordinary actions, device registration or key replacement")
        throw OwnerRecoveryExecutor.Failure.invalidResponse
    }
}

@MainActor final class OwnerRecoveryExecutorTests: XCTestCase {
    private let fingerprint = String(repeating:"c",count:64)
    private enum WriteFailure: Error { case failed }
    private func fixture() throws -> OwnerAccount {
        var owner = try OwnerAccount(server:"recovery.invalid")
        owner.credentials = try OwnerCredentials(deviceID:String(repeating:"a",count:32),deviceSecret:String(repeating:"b",count:64)); owner.registrationPhase = nil
        var object = try OwnerObject(masterKey:owner.masterKey,label:"Original",kind:"call",phone:"+12025550123")
        object.numberID = 7; object.pending = nil; object.available = true; owner.objects = [object]
        var key = try OwnerIssuedKey(owner:owner,label:"Guest",numberIDs:[7],welcome:"Original welcome",nativeOnly:false,confirmation:true)
        key.keyID = 21; key.pending = nil; key.state = .paused; owner.issuedKeys = [key]
        owner.queueKeySettings(key.id)
        return owner
    }
    private func reopen(_ owner: OwnerAccount) throws -> OwnerAccount {
        let value = try JSONDecoder().decode(OwnerAccount.self,from:JSONEncoder().encode(owner)); try value.validate(); return value
    }
    func testLostRegistrationObjectAndKeyRepliesResumeWithoutChangingSecretsOrPreparedCipher() async throws {
        let original = try fixture(), api = RecoveryAPI()
        var saved = original
        api.lose = ["registration","object","key"]
        api.beforeMutation = { step in
            let plan = try XCTUnwrap(saved.recoveryPlan)
            XCTAssertEqual(try plan.sourceOwner(),original)
            if step == "key" { XCTAssertEqual(plan.preparedKeys.count,1) }
        }
        var finished = false
        for _ in 0..<4 {
            do {
                _ = try await OwnerRecoveryExecutor.run(owner:saved,fingerprint:fingerprint,api:api,checkpoint:{ saved = try self.reopen($0) })
                finished = true; break
            } catch let error as URLError { XCTAssertEqual(error.code,.networkConnectionLost) }
        }
        XCTAssertTrue(finished); XCTAssertNil(saved.recoveryPlan)
        XCTAssertEqual(api.registrations,1); XCTAssertEqual(api.rows.count,1); XCTAssertEqual(api.keys.count,1)
        for step in ["object","key"] {
            let bodies = api.requests.filter { $0.0 == step }.map(\.1)
            XCTAssertEqual(bodies.count,2); XCTAssertEqual(bodies.first,bodies.last)
        }
        XCTAssertEqual(saved.credentials,original.credentials); XCTAssertEqual(saved.masterKey,original.masterKey)
        XCTAssertEqual(saved.issuedKeys?.first?.wrappedSecrets,original.issuedKeys?.first?.wrappedSecrets)
        XCTAssertEqual(saved.issuedKeys?.first?.state,.paused)
        XCTAssertEqual(saved.bundleRefreshQueue,original.bundleRefreshQueue,"Pending settings must remain queued for the same recovered key UUID")
        XCTAssertEqual(try saved.recoveryArchives?.first?.sourceOwner(),original)
    }
    func testFailedInitialCheckpointNeverRegistersOrMutatesServer() async throws {
        let owner = try fixture(), api = RecoveryAPI()
        do { _ = try await OwnerRecoveryExecutor.run(owner:owner,fingerprint:fingerprint,api:api,checkpoint:{ _ in throw WriteFailure.failed }); XCTFail("Failed checkpoint was ignored") }
        catch WriteFailure.failed { }
        XCTAssertEqual(api.registrations,0); XCTAssertTrue(api.requests.isEmpty)
    }
    func testFailedPreparedKeyCheckpointNeverTransmitsItsRandomizedRequest() async throws {
        let original = try fixture(), api = RecoveryAPI()
        var saved = original
        do {
            _ = try await OwnerRecoveryExecutor.run(owner:original,fingerprint:fingerprint,api:api,checkpoint:{ value in
                if value.recoveryPlan?.preparedKeys.isEmpty == false { throw WriteFailure.failed }
                saved = try self.reopen(value)
            }); XCTFail("Failed prepared-key write was ignored")
        } catch WriteFailure.failed { }
        XCTAssertEqual(api.rows.count,1); XCTAssertTrue(api.keys.isEmpty)
        XCTAssertEqual(saved.recoveryPlan?.restoredObjects.count,1); XCTAssertTrue(saved.recoveryPlan?.preparedKeys.isEmpty == true)
        _ = try await OwnerRecoveryExecutor.run(owner:saved,fingerprint:fingerprint,api:api,checkpoint:{ saved = try self.reopen($0) })
        XCTAssertNil(saved.recoveryPlan); XCTAssertEqual(api.rows.count,1); XCTAssertEqual(api.keys.count,1)
    }
    func testFinalWriteFailureKeepsOriginalOwnerAndCompletesFromSavedAcknowledgements() async throws {
        let original = try fixture(), api = RecoveryAPI()
        var saved = original
        do {
            _ = try await OwnerRecoveryExecutor.run(owner:original,fingerprint:fingerprint,api:api,checkpoint:{ value in
                if value.recoveryPlan == nil { throw WriteFailure.failed }
                saved = try self.reopen(value)
            }); XCTFail("Failed final write was ignored")
        } catch WriteFailure.failed { }
        XCTAssertEqual(saved.objects?.first?.numberID,7)
        XCTAssertEqual(saved.recoveryPlan?.restoredKeys.count,1)
        let mutations = api.requests.count
        _ = try await OwnerRecoveryExecutor.run(owner:saved,fingerprint:fingerprint,api:api,checkpoint:{ saved = try self.reopen($0) })
        XCTAssertEqual(api.requests.count,mutations); XCTAssertNil(saved.recoveryPlan)
        XCTAssertEqual(saved.objects?.first?.numberID,101)
        XCTAssertEqual(try saved.recoveryArchives?.first?.sourceOwner(),original)
    }
    func testStopAfterCheckpointAndNonAuthFailuresNeverReRegister() async throws {
        let owner = try fixture(), stoppedAPI = RecoveryAPI()
        var active = true
        do { _ = try await OwnerRecoveryExecutor.run(owner:owner,fingerprint:fingerprint,api:stoppedAPI,checkpoint:{ _ in active = false },shouldContinue:{ active }); XCTFail("Stopped operation continued") }
        catch OwnerRecoveryExecutor.Failure.stopped { }
        XCTAssertEqual(stoppedAPI.registrations,0); XCTAssertTrue(stoppedAPI.requests.isEmpty)
        for failure in [OwnerAPI.Failure(status:403,code:"wrong_device") as Error,URLError(.notConnectedToInternet)] {
            let api = RecoveryAPI(); api.initialError = failure
            do { _ = try await OwnerRecoveryExecutor.run(owner:owner,fingerprint:fingerprint,api:api,checkpoint:{ _ in XCTFail("Non-auth failure saved a replacement plan") }); XCTFail("Failure was hidden") }
            catch { }
            XCTAssertEqual(api.registrations,0); XCTAssertTrue(api.requests.isEmpty)
        }
        let known = RecoveryAPI(); known.known = true
        do { _ = try await OwnerRecoveryExecutor.run(owner:owner,fingerprint:fingerprint,api:known,checkpoint:{ _ in XCTFail("Known server was recreated") }); XCTFail("Known owner was recreated") }
        catch OwnerRecoveryExecutor.Failure.alreadyKnown { }
        XCTAssertEqual(known.registrations,0); XCTAssertTrue(known.requests.isEmpty)
    }
    func testTaskCancellationDuringReadOnlyProbeNeverRegistersOrWritesCheckpoint() async throws {
        let owner = try fixture(), api = RecoveryAPI()
        api.beforeSync = { withUnsafeCurrentTask { $0?.cancel() } }
        let task = Task { () -> Bool in
            do {
                _ = try await OwnerRecoveryExecutor.run(owner:owner,fingerprint:fingerprint,api:api,checkpoint:{ _ in XCTFail("Cancelled operation wrote a checkpoint") })
                return false
            } catch OwnerRecoveryExecutor.Failure.stopped { return true }
            catch { XCTFail("Unexpected cancellation result: \(error)"); return false }
        }
        let stopped = await task.value
        XCTAssertTrue(stopped); XCTAssertEqual(api.registrations,0); XCTAssertTrue(api.requests.isEmpty)
    }

}
