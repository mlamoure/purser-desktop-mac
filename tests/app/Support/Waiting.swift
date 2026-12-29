import Foundation

/// Waits for the thing itself, never for a time. The limit is long because the Mac may be busy; it
/// costs time only when something is wrong. Returns whether it happened.
@MainActor func happens(
    within limit: Duration = .seconds(30), _ isTrue: () throws -> Bool
) async rethrows -> Bool {
    let end = ContinuousClock.now + limit
    while ContinuousClock.now < end {
        if try isTrue() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return try isTrue()
}
