/// One row's glow: what it looked like before, and who changed it.
public struct Glow<Row: Sendable>: Sendable {
    /// The row before the change. Nil when it is new, or when nothing it shows changed.
    public let previous: Row?
    /// The agent's name when an agent made the change.
    public let agentName: String?
    /// When it began. It lasts `RowGlow.duration`.
    public let started: ContinuousClock.Instant
}

/// Which rows of one table changed a moment ago. It draws nothing.
///
/// Give it each notice with `expect`, and each answer that follows the first with `apply`. The first
/// answer after a page opens only catches up, so it is not a change.
@MainActor public final class RowGlow<Row: Identifiable & Sendable> {
    /// Four seconds.
    public static var duration: Duration { .seconds(4) }

    /// Called with the rows that began or stopped to glow.
    public var onChange: ((Set<Row.ID>) -> Void)?

    private struct Lit {
        let glow: Glow<Row>
        let serial: Int
    }

    /// A notice that waits for the answer that shows its change.
    private struct Expected {
        let serial: Int
        var names: Set<String>
        let agentName: String?
        let isBulk: Bool
    }

    private let clock: any Clock<Duration>
    private var lit: [Row.ID: Lit] = [:]
    private var expected: [Expected] = []
    /// The rows the table shows, by the name a notice has for them.
    private var shown: [String: Row.ID] = [:]
    private var serial = 0

    public convenience init() { self.init(clock: .continuous) }

    init(clock: any Clock<Duration>) { self.clock = clock }

    /// A notice still waits for its answer.
    var isExpecting: Bool { !expected.isEmpty }

    /// The row's glow. Nil when it does not glow.
    public func state(of id: Row.ID) -> Glow<Row>? { lit[id]?.glow }

    /// A notice came; the answer that shows the change usually follows. If none does within a
    /// second, the rows it names glow by themselves. A row the table does not have yet keeps the
    /// notice for five seconds, so that a late answer still brings the agent's name.
    public func expect(_ notice: ChangeNotice, in rows: [Row]) {
        show(rows)
        hold(notice)
    }

    /// A new answer replaced `old` with `new`: what differs glows, and so does what a notice names.
    /// After a bulk notice nothing does.
    public func apply(
        old: [Row], new: [Row], notice: ChangeNotice?, differs: (Row, Row) -> Bool
    ) {
        show(new)
        if let notice { hold(notice) }
        if expected.contains(where: \.isBulk) {
            // The bulk one stays: the table may be made of several reads, each with its own answer.
            expected.removeAll { !$0.isBulk }
            return
        }
        let before = Dictionary(old.map { ($0.id, $0) }) { first, _ in first }
        var changes = takeNamed()
        for row in new {
            let was = before[row.id]
            if let was, !differs(was, row) { continue }
            changes[row.id, default: Change()].previous = was
        }
        light(changes)
    }

    /// Forgets everything: the table shows something else now.
    public func clear() {
        let ids = Set(lit.keys)
        lit = [:]
        expected = []
        shown = [:]
        if !ids.isEmpty { onChange?(ids) }
    }

    private struct Change {
        var previous: Row?
        var agentName: String?
    }

    private func show(_ rows: [Row]) {
        shown = Dictionary(rows.map { (Self.name(String(describing: $0.id)), $0.id) }) { $1 }
    }

    /// The server writes a UUID in lower case, Swift in upper case.
    private static func name(_ id: String) -> String { id.lowercased() }

    private func hold(_ notice: ChangeNotice) {
        serial += 1
        let held = serial
        expected.append(
            Expected(
                serial: held, names: Set(notice.rows.map { Self.name($0.id) }),
                agentName: notice.agentName, isBulk: notice.isBulk))
        Task { [weak self, clock] in
            try? await clock.sleep(for: .seconds(1))
            if let self, expected.contains(where: { $0.serial == held && !$0.isBulk }) {
                light(takeNamed(by: held))
            }
            try? await clock.sleep(for: .seconds(4))
            self?.expected.removeAll { $0.serial == held }
        }
    }

    /// The rows in the table that waiting notices name, or that one of them does. Those notices no
    /// longer wait for them.
    private func takeNamed(by serial: Int? = nil) -> [Row.ID: Change] {
        var changes: [Row.ID: Change] = [:]
        for index in expected.indices where serial == nil || expected[index].serial == serial {
            for name in expected[index].names {
                guard let id = shown[name] else { continue }
                expected[index].names.remove(name)
                let agentName = expected[index].agentName ?? changes[id]?.agentName
                changes[id] = Change(agentName: agentName)
            }
        }
        expected.removeAll { !$0.isBulk && $0.names.isEmpty }
        return changes
    }

    private func light(_ changes: [Row.ID: Change]) {
        if changes.isEmpty { return }
        serial += 1
        let batch = serial
        for (id, change) in changes {
            // A second change within the glow keeps what the first one said.
            let earlier = lit[id]?.glow
            let glow = Glow(
                previous: change.previous ?? earlier?.previous,
                agentName: change.agentName ?? earlier?.agentName, started: .now)
            lit[id] = Lit(glow: glow, serial: batch)
        }
        let ids = Set(changes.keys)
        Task { [weak self, clock] in
            try? await clock.sleep(for: Self.duration)
            self?.fade(ids, batch)
        }
        onChange?(ids)
    }

    private func fade(_ ids: Set<Row.ID>, _ batch: Int) {
        let over = ids.filter { lit[$0]?.serial == batch }
        if over.isEmpty { return }
        for id in over { lit[id] = nil }
        onChange?(over)
    }
}
