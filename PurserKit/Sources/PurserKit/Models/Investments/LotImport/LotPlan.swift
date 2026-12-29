import PurserAPI

typealias LotCapture = Components.Schemas.CaptureOut
typealias LotSymbolPlan = Components.Schemas.SymbolPlanOut

/// The columns of the preview.
public enum LotPlanColumn: String, CaseIterable, Sendable {
    case holding, added, closed, updated, unchanged, refused

    public var title: String {
        switch self {
        case .holding: "Holding"
        case .added: "Added"
        case .closed: "Closed"
        case .updated: "Updated"
        case .unchanged: "Unchanged"
        case .refused: "Refused"
        }
    }
}

/// What the server says an import of lots does.
struct LotPlan {
    let capture: LotCapture
    let values: Values

    private static let added: Set = ["new_lot"]
    private static let closed: Set = ["closed_lot", "closed_record"]
    private static let updated: Set = ["fill_basis", "replace_basis", "assign_ref", "assign_plan"]

    private static func count(_ plan: LotSymbolPlan, _ kinds: Set<String>) -> Int {
        plan.changes.count { kinds.contains($0.kind) }
    }

    private var asOf: String { values.day(LedgerDay(capture.asOf)) }

    /// How many holdings have nothing refused.
    var clean: Int { capture.symbols.count { $0.conflicts.isEmpty } }
    var hasRefused: Bool { capture.symbols.contains { !$0.conflicts.isEmpty } }

    /// A line for each holding. One with refused rows has the reasons under it.
    var rows: [TaxRow<LotPlanColumn>] {
        capture.symbols.map { plan in
            func number(_ count: Int, tone: ChartTone = .plain) -> HoldingCell {
                HoldingCell(values.number(count), tone: count == 0 ? .secondary : tone)
            }
            var row = TaxRow<LotPlanColumn>(
                id: plan.symbol,
                [
                    .holding: HoldingCell(plan.symbol),
                    .added: number(Self.count(plan, Self.added)),
                    .closed: number(Self.count(plan, Self.closed)),
                    .updated: number(Self.count(plan, Self.updated)),
                    .unchanged: number(plan.unchanged),
                    .refused: number(plan.conflicts.count, tone: .negative),
                ])
            if !plan.conflicts.isEmpty {
                row.children = plan.conflicts.enumerated().map { index, item in
                    var reason = TaxRow<LotPlanColumn>(
                        id: "\(plan.symbol).\(index)",
                        [.holding: HoldingCell(item.message ?? values.reason(item.kind))])
                    reason.isQuiet = true
                    return reason
                }
            }
            return row
        }
    }

    /// `Lots as of Dec 26, 2026`
    var status: String {
        capture.retry
            ? "Imported before, as of \(asOf). Nothing to change." : "Lots as of \(asOf)"
    }

    /// What the table does not say.
    var notes: [String] {
        guard !capture.retry else { return [] }
        let recounts = capture.symbols.flatMap { plan in
            plan.changes.compactMap { change -> String? in
                guard change.kind == "recount", let quantity = change.quantity else { return nil }
                return "\(plan.symbol): shares set to \(values.quantity(quantity))"
            }
        }
        let stale = capture.symbols.filter(\.stale).map {
            "\($0.symbol): open lots older than the capture of "
                + "\(values.day(LedgerDay($0.latestCaptureAsOf ?? ""))), not applied."
        }
        return recounts + stale + (capture.repeatOf == nil ? [] : ["Same lots as before."])
    }

    /// What an import did.
    var done: String {
        var words: String
        if capture.retry {
            words = "Imported before, as of \(asOf). Nothing changed."
        } else {
            let skipped = Set(capture.skippedSymbols ?? [])
            let closed = capture.symbols.filter { !skipped.contains($0.symbol) }
                .reduce(0) { $0 + Self.count($1, Self.closed) }
            words =
                "Imported: "
                + values.count((capture.createdLots ?? []).count, "new lot", "new lots")
                + (closed > 0
                    ? " and \(values.count(closed, "closed lot", "closed lots"))" : "")
                + ", as of \(asOf)."
        }
        if let skipped = capture.skippedSymbols, !skipped.isEmpty {
            words += " Skipped \(skipped.joined(separator: ", "))."
        }
        return words
    }
}
