import Observation

/// What the page says of what is held, in its figures or in one of its lots. The gain follows from
/// it.
struct HeldFigures: Identifiable, Hashable, Sendable {
    /// The position's or the lot's.
    let id: String
    let shares: String?
    let value: String?
    let costBasis: String?
    var plan: String?
}

extension Glow where Row == HeldFigures {
    /// What a holding or a lot was before.
    func words(now held: HeldFigures) -> String? {
        words { old in
            replaced(
                (old.shares.map { "\($0) shares" }, held.shares.map { "\($0) shares" }),
                (old.value, held.value),
                (old.costBasis.map { "\($0) cost" }, held.costBasis.map { "\($0) cost" }),
                (old.plan, held.plan))
        }
    }
}

/// What changed a moment ago on a holding's page: its figures, or some of its lots.
@MainActor @Observable final class HoldingChanges {
    struct Shown: Equatable, Sendable {
        let position: HeldFigures
        let lots: [HeldFigures]

        var all: [HeldFigures] { [position] + lots }
    }

    /// The agent that changed the figures, and what they were.
    private(set) var figures: String?
    @ObservationIgnored var onGlow: ((Set<String>, _ isLit: Bool) -> Void)?
    @ObservationIgnored private let glow = RowGlow<HeldFigures>()
    /// The last complete answer, which the next is compared with. A notice from before the first is
    /// about nothing that was on screen.
    @ObservationIgnored private(set) var shown: Shown?
    @ObservationIgnored private var notices: Watch?
    @ObservationIgnored private var following: Task<Void, Never>?

    isolated deinit { following?.cancel() }

    /// Compares each complete answer with the one before it. `read` gives nil while there is none.
    func start(_ reads: Reads, isPaused: Bool, read: @escaping @MainActor () -> Shown?) {
        glow.follow { [weak self] ids, isLit in
            guard let self else { return }
            sayFigures()
            let lots = ids.filter { $0 != self.shown?.position.id }
            if !lots.isEmpty { onGlow?(lots, isLit) }
        }
        notices = reads.onChange { [weak self] in self?.expect($0) }
        if isPaused { pause(true) }
        following = Task { [weak self] in
            for await shown in Observations({ read() }) {
                guard let self else { return }
                if let shown { take(shown) }
            }
        }
    }

    func pause(_ on: Bool) { on ? notices?.pause() : notices?.resume() }

    func expect(_ notice: ChangeNotice) { glow.expect(notice, in: shown?.all ?? []) }

    /// What the lot was before a change of a moment ago, and the agent that made it.
    func lot(_ id: String) -> String? {
        guard let now = shown?.lots.first(where: { $0.id == id }) else { return nil }
        return glow.state(of: id)?.words(now: now)
    }

    private func take(_ new: Shown) {
        let old = shown
        shown = new
        // The first answer only catches up, and so does that of another position.
        guard let old, old.position.id == new.position.id else { return glow.clear() }
        glow.apply(old: old.all, new: new.all, notice: nil) { $0 != $1 }
        // Figures that went back to what they were have nothing to say of it.
        sayFigures()
    }

    private func sayFigures() {
        let now = shown.flatMap { shown in
            glow.state(of: shown.position.id).map { $0.words(now: shown.position) }
        }
        if figures != now ?? nil { figures = now ?? nil }
    }
}

extension HoldingPageModel {
    /// Lots that changed begin to glow, or stop: `change(onLot:)` has other words then.
    public var onGlow: ((Set<String>, _ isLit: Bool) -> Void)? {
        get { changes.onGlow }
        set { changes.onGlow = newValue }
    }

    /// While the figures glow with a change: the agent that made it, and what they were before, as
    /// `Purser Agent · was 60 shares, $15,513.00`.
    public var figuresChange: String? { changes.figures }

    /// The same of a lot, by its id.
    public func change(onLot id: String) -> String? { changes.lot(id) }

    /// The figures and the lots, once all of them are here.
    var shownNow: HoldingChanges.Shown? {
        guard let pages = lots?.pages, let held = pages.first?.position else { return nil }
        let values = session.values
        func money(_ text: String?) -> String? {
            Money(text).map { values.money($0, currency: currency) }
        }
        return HoldingChanges.Shown(
            position: HeldFigures(
                id: held.id, shares: values.quantity(held.quantity), value: money(held.marketValue),
                costBasis: money(held.costBasis)),
            lots: pages.flatMap(\.lots).map {
                HeldFigures(
                    id: $0.id, shares: values.quantity($0.remaining), value: money($0.marketValue),
                    costBasis: money($0.remainingBasis), plan: $0.plan)
            })
    }
}
