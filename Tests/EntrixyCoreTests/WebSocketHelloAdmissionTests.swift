import XCTest
@testable import EntrixyCore

final class WebSocketHelloAdmissionTests: XCTestCase {
    func testConcurrentSnapshotAndWatchersRespectOneIdentityWindow() async throws {
        let gate = WebSocketHelloAdmission(interval: .milliseconds(40))
        let clock = ContinuousClock()
        let start = clock.now
        try await gate.enter("guest:one")
        async let snapshot: Void = gate.enter("guest:one")
        async let watcher: Void = gate.enter("guest:one")
        _ = try await (snapshot, watcher)
        XCTAssertGreaterThanOrEqual(start.duration(to: clock.now), .milliseconds(80))
    }

    func testOtherIdentityDoesNotWaitForFirstIdentity() async throws {
        let gate = WebSocketHelloAdmission(interval: .seconds(60))
        try await gate.enter("guest:one")
        try await gate.enter("guest:two")
        try await gate.enter("host:one")
    }

    func testCancellationStopsPendingHelloWithoutConsumingAnAdmission() async throws {
        let gate = WebSocketHelloAdmission(interval: .milliseconds(40))
        try await gate.enter("guest:one")
        let pending = Task { try await gate.enter("guest:one") }
        pending.cancel()
        do { try await pending.value; XCTFail("Cancelled hello was admitted") }
        catch is CancellationError {} catch { XCTFail("Unexpected error: \(error)") }
        try await gate.enter("guest:one")
    }
}
