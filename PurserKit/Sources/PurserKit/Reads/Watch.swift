/// Holds a read, or a wait for notices, open. Releasing it cancels.
@MainActor public final class Watch {
    enum Step {
        case pause, resume, cancel
    }

    private var act: (@MainActor (Step) -> Void)?

    init(_ act: @escaping @MainActor (Step) -> Void) { self.act = act }

    isolated deinit { cancel() }

    /// Stops reading while the page is out of sight or its window is minimised.
    public func pause() { act?(.pause) }

    /// Reads again. What changed meanwhile arrives as a change.
    public func resume() { act?(.resume) }

    /// Nothing arrives after this.
    public func cancel() {
        act?(.cancel)
        act = nil
    }
}

/// What a read came to.
enum Outcome {
    case reading(Reading)
    case failure(PurserError)

    var isValue: Bool { if case .reading(let reading) = self { !reading.isRefusal } else { false } }
}

/// One request that is read for everyone who watches it.
@MainActor final class SharedRead {
    let id: String
    var watchers: [Int: Watcher] = [:]
    var isPaused = false
    /// The last good answer, then what went wrong since. Someone who starts to watch gets both.
    private(set) var current: [Outcome] = []
    /// The server's last answer, good or not.
    private var answer: Reading?
    private var failure: PurserError?

    init(id: String) { self.id = id }

    func take(_ reading: Reading) {
        answer = reading
        failure = nil
        hand(.reading(reading))
    }

    func take(_ error: PurserError) {
        // Once is enough while the server stays away.
        if failure == error { return }
        failure = error
        hand(.failure(error))
    }

    /// The last answer still holds. The pages know, unless a failure came in between.
    func isCurrent() {
        guard failure != nil, let answer else { return }
        take(answer)
    }

    private func hand(_ outcome: Outcome) {
        current.follow(with: outcome)
        for watcher in watchers.values { watcher.take(outcome) }
    }
}

/// Hands one page its answers in order, each decoded away from the main actor.
@MainActor final class Watcher {
    var isPaused = false { didSet { deliver() } }
    private var isCancelled = false
    private var waiting: [Outcome] = []
    private var delivering: Task<Void, Never>?
    /// Decodes an outcome and returns what hands it to the page.
    private let prepare: @MainActor (Outcome) async -> @MainActor () -> Void

    init(_ prepare: @escaping @MainActor (Outcome) async -> @MainActor () -> Void) {
        self.prepare = prepare
    }

    /// Kept while paused. A page that is behind gets the newest answer only.
    func take(_ outcome: Outcome) {
        waiting.follow(with: outcome)
        deliver()
    }

    func cancel() {
        isCancelled = true
        waiting = []
        delivering?.cancel()
    }

    private func deliver() {
        guard delivering == nil, !isPaused, !waiting.isEmpty else { return }
        delivering = Task {
            while !isPaused, !waiting.isEmpty {
                let mark = Timing.posts.beginInterval("Read", id: Timing.posts.makeSignpostID())
                let hand = await prepare(waiting.removeFirst())
                Timing.posts.endInterval("Read", mark)
                if isCancelled { return }
                hand()
            }
            delivering = nil
        }
    }
}

extension [Outcome] {
    /// A value replaces everything before it. A failure replaces only the failure before it, because
    /// the last value is still the one to show.
    fileprivate mutating func follow(with outcome: Outcome) {
        removeAll { outcome.isValue || !$0.isValue }
        append(outcome)
    }
}
