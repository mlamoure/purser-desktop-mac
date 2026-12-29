import AppKit
import PurserKit
import os

extension Timing {
    /// Marks from now until what this turn changes is drawn. `sinceEvent` is for what a key or a
    /// click asked for: the mark then also says how long ago that was, which counts the time it
    /// waited for the main thread.
    @MainActor static func untilDrawn(_ name: StaticString, sinceEvent: Bool = false) {
        let state = posts.beginInterval(name, id: posts.makeSignpostID())
        let asked = sinceEvent ? eventTime : nil
        drawn.append {
            guard let asked else { return posts.endInterval(name, state) }
            let milliseconds = 1000 * (ProcessInfo.processInfo.systemUptime - asked)
            posts.endInterval(name, state, "after \(milliseconds) ms")
        }
        guard drawn.count == 1 else { return }
        // Core Animation hands over what changed as the run loop goes to sleep, at 2,000,000 in the
        // order there; this comes right after it. A transaction's own end would count the
        // animations too, and the last place in the order the freeing of the page that was left.
        let activities = CFRunLoopActivity([.beforeWaiting, .exit]).rawValue
        let observer = CFRunLoopObserverCreateWithHandler(nil, activities, false, 2_000_001) {
            _, _ in
            MainActor.assumeIsolated {
                let ends = drawn
                drawn = []
                for end in ends { end() }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    @MainActor private static var drawn: [() -> Void] = []

    /// When the key or the click that is being handled was made. The app keeps the last event after
    /// it was handled, so an old one is not what this is about.
    @MainActor private static var eventTime: TimeInterval? {
        let now = ProcessInfo.processInfo.systemUptime
        if let event = NSApp.currentEvent,
            [.keyDown, .leftMouseDown, .leftMouseUp].contains(event.type)
        {
            return now - event.timestamp < 5 ? event.timestamp : nil
        }
        // On macOS 26 another event is often the current one by the time a click in the sidebar has
        // opened its page. The system still knows when the click was.
        let ago = [CGEventType.keyDown, .leftMouseDown, .leftMouseUp].map {
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0)
        }
        return ago.min().flatMap { $0 < 5 ? now - $0 : nil }
    }
}

/// The longest stretch for which the main thread was busy while a table scrolled. It looks at the
/// run loop from the first movement until the table has rested, and marks the scroll as `Scroll`.
@MainActor final class ScrollWatch {
    private var observer: CFRunLoopObserver?
    private var state: OSSignpostIntervalState?
    private var busySince = ContinuousClock.now
    private var lastMoved = ContinuousClock.now
    private var longest = Duration.zero
    private var turns = 0
    private var ending: Task<Void, Never>?

    /// How long a table rests before its scroll is over.
    private static let rest = Duration.milliseconds(300)

    func moved() {
        lastMoved = .now
        guard observer == nil else { return }
        state = Timing.posts.beginInterval("Scroll", id: Timing.posts.makeSignpostID())
        (busySince, longest, turns) = (.now, .zero, 0)
        let activities = CFRunLoopActivity([.afterWaiting, .beforeWaiting]).rawValue
        observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, .max) {
            [weak self] _, activity in
            MainActor.assumeIsolated { self?.turned(activity) }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        ending = Task { [weak self] in
            while let left = self?.untilRested, left > .zero { try? await Task.sleep(for: left) }
            self?.end()
        }
    }

    private var untilRested: Duration { Self.rest - (ContinuousClock.now - lastMoved) }

    private func turned(_ activity: CFRunLoopActivity) {
        if activity == .afterWaiting {
            busySince = .now
        } else {
            longest = max(longest, ContinuousClock.now - busySince)
            turns += 1
        }
    }

    private func end() {
        if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        observer = nil
        guard let state else { return }
        self.state = nil
        let (milliseconds, turns) = (longest / .milliseconds(1), turns)
        Timing.posts.endInterval("Scroll", state, "longest \(milliseconds) ms, turns \(turns)")
    }
}
