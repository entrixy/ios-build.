import Foundation

/// The server quietly closes repeated hello frames for one identity within
/// five seconds (w/server.php HELLO_MIN_INTERVAL_S). Share admission across
/// snapshots, watchers and API instances; waiting never resends an action.
actor WebSocketHelloAdmission {
    static let shared = WebSocketHelloAdmission()
    private let interval: Duration
    private let clock = ContinuousClock()
    private var last: [String: ContinuousClock.Instant] = [:]

    init(interval: Duration = .seconds(5)) { self.interval = interval }

    func enter(_ identity: String) async throws {
        while let previous = last[identity] {
            let ready = previous.advanced(by: interval)
            if clock.now >= ready { break }
            try await clock.sleep(until: ready)
            // Actor reentrancy: another waiter may have entered while asleep.
        }
        try Task.checkCancellation()
        let now = clock.now
        last = last.filter { $0.value.duration(to: now) < .seconds(60) }
        last[identity] = now
    }
}
