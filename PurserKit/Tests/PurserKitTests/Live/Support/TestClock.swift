import Foundation
import Synchronization
import Testing

/// A clock that stands still until the test moves it.
final class TestClock: Clock, Sendable {
    struct Instant: InstantProtocol {
        var offset = Duration.zero
        func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
        func duration(to other: Instant) -> Duration { other.offset - offset }
        static func < (one: Instant, other: Instant) -> Bool { one.offset < other.offset }
    }

    private struct Sleeper {
        let length: Duration
        let deadline: Instant
        let wake: CheckedContinuation<Void, any Error>
    }

    private struct State {
        var now = Instant()
        var sleepers: [Int: Sleeper] = [:]
        var serial = 0
    }

    private let state = Mutex(State())
    var now: Instant { state.withLock { $0.now } }
    var minimumResolution: Swift.Duration { .zero }

    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        let id = state.withLock { state in
            state.serial += 1
            return state.serial
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { wake in
                let isDone = state.withLock { state in
                    // Checked under the lock: a cancellation comes either before or finds it here.
                    if Task.isCancelled || deadline <= state.now { return true }
                    state.sleepers[id] = Sleeper(
                        length: state.now.duration(to: deadline), deadline: deadline, wake: wake)
                    return false
                }
                if isDone {
                    wake.resume(
                        with: Task.isCancelled ? .failure(CancellationError()) : .success(()))
                }
            }
        } onCancel: {
            state.withLock { $0.sleepers.removeValue(forKey: id) }?.wake.resume(
                throwing: CancellationError())
        }
    }

    /// What anyone waits for now, as they asked for it.
    var waits: [Duration] { state.withLock { $0.sleepers.values.map(\.length).sorted() } }

    /// Moves on, and wakes whoever is due. What they start to wait for next counts from the new time.
    func advance(by duration: Duration) {
        let due = state.withLock { state in
            state.now = state.now.advanced(by: duration)
            let due = state.sleepers.filter { $0.value.deadline <= state.now }
            for id in due.keys { state.sleepers[id] = nil }
            return due.sorted { ($0.value.deadline, $0.key) < ($1.value.deadline, $1.key) }
        }
        for sleeper in due { sleeper.value.wake.resume() }
    }

    /// Waits until someone sleeps for exactly this long, then lets that time pass. `waits` is how
    /// many do, where two wait equally long.
    func pass(
        _ duration: Duration, waits count: Int = 1,
        _ location: SourceLocation = #_sourceLocation
    ) async {
        await eventually("nobody waits \(duration), only \(waits)", location) {
            waits.count { $0 == duration } >= count
        }
        advance(by: duration)
    }
}
