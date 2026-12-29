import Foundation
import PurserAPI

public enum StepColumn: String, CaseIterable, Sendable {
    case name, bar, amount

    public var title: String {
        switch self {
        case .name: "Change"
        case .bar: ""
        case .amount: "Amount"
        }
    }
}

public enum BreakdownColumn: String, CaseIterable, Sendable {
    case name, start, added, gain, yourReturn, versus, end

    public var title: String {
        switch self {
        case .name: "Name"
        case .start: "Start value"
        case .added: "You added"
        case .gain: "Gain"
        case .yourReturn: "Your return"
        case .versus: "vs benchmark"
        case .end: "Value now"
        }
    }
}

/// Makes the rows of the two tables of a period. Every amount in them is one the server sent.
struct PerformanceTables {
    let query: InvestmentQuery
    let currency: String
    let values: Values

    private var figures: HoldingCells {
        HoldingCells(currency: currency, benchmark: nil, values: values)
    }

    // MARK: Where the change came from

    func steps(_ read: PerfRead) -> [AnalysisRow<StepColumn>] {
        let bars = Self.bars(read.steps.map { ($0.kindKey, Money($0.amount) ?? .nothing) })
        return zip(read.steps, bars).map { step, bar in
            let isEnd = step.kindKey == "start" || step.kindKey == "end"
            let amount = Money(step.amount)
            let label = label(of: step.kindKey, read.period)
            let isToned = ["market", "income", "fees"].contains(step.kindKey)
            let words = values.money(amount, currency: currency, sign: isEnd ? .automatic : .always)
            var row = AnalysisRow<StepColumn>(
                id: step.kindKey,
                [
                    .name: HoldingCell(label),
                    .amount: HoldingCell(
                        words, tone: isToned ? amount?.tone ?? .plain : .plain,
                        exact: amount?.string),
                ])
            // A table has one total, which it keeps at its foot: what the steps add up to.
            row.isTotal = step.kindKey == "end"
            row.bar = bar
            row.bar?.words = amount.map { isEnd ? "Worth \(words)" : moved($0) } ?? words
            row.anchor = AgentAnchor(
                label: "\(label) · \(words)",
                anchor: query.breakdown(by: "steps", row: step.kindKey))
            return row
        }
    }

    /// `Up $1,968.18`, `Down $1,465.02`
    private func moved(_ amount: Money) -> String {
        guard !amount.isZero else { return "No change" }
        let size = values.money(amount.isNegative ? amount.negated : amount, currency: currency)
        return "\(amount.isNegative ? "Down" : "Up") \(size)"
    }

    private func label(of kind: String, _ period: Components.Schemas.PerfPeriodOut) -> String {
        switch kind {
        case "start": "Value on \(values.day(LedgerDay(period.openingDate)))"
        case "end": "Value on \(values.day(LedgerDay(period.end)))"
        default: values.choice(.performanceStep, kind)
        }
    }

    /// Each bar begins where the one before ended, so that the last ends at the value there is.
    /// Only places on the screen come from here.
    static func bars(_ steps: [(kind: String, amount: Money)]) -> [AnalysisBar] {
        var reached = Decimal.zero
        let spans = steps.map { kind, amount -> (low: Decimal, high: Decimal, tone: ChartTone) in
            let size = amount.decimal
            if kind == "start" || kind == "end" {
                reached = size
                return (min(0, size), max(0, size), .plain)
            }
            let before = reached
            reached += size
            let tone: ChartTone =
                kind == "joined" || kind == "added" ? .secondary : amount.gainTone
            return (min(before, reached), max(before, reached), tone)
        }
        let bottom = min(0, spans.map(\.low).min() ?? 0)
        let whole = max(spans.map(\.high).max() ?? 0, 0) - bottom
        return spans.map { span in
            AnalysisBar(
                start: ChartGeometry.position(span.low - bottom, of: whole),
                end: ChartGeometry.position(span.high - bottom, of: whole), tone: span.tone)
        }
    }

    // MARK: Who did the work

    func breakdown(
        _ rows: [Components.Schemas.PerfRowOut], of read: PerfRead, by grouping: HoldingsGrouping
    ) -> [AnalysisRow<BreakdownColumn>] {
        let benchmark = read.benchmarks.first
        let isTarget = benchmark?.symbol == Values.targetMix
        var made = rows.map { row -> AnalysisRow<BreakdownColumn> in
            let name = name(of: row)
            var made = AnalysisRow<BreakdownColumn>(
                id: "\(row.kindKey):\(row.key)",
                [
                    .name: name, .start: figures.money(row.startValue),
                    .added: added(row.moneyAdded, joined: row.joined),
                    .gain: figures.gain(row.gain),
                    .yourReturn: rate(row._return, reason: row.reason),
                    .end: figures.money(row.endValue),
                ])
            // What has no return of its own to compare: the rest of the scope is in it.
            let isRest =
                row.kindKey == "other" || (row.kindKey == "asset_class" && row.key == "cash")
            made.cells[.versus] =
                isRest
                ? HoldingCell("")
                : isTarget
                    ? HoldingCell.none(values.reason("scope_only"))
                    : versus(row.vsBenchmarkPoints, reason: row.reason, benchmark)
            if row.kindKey == "asset_class", let one = AssetClass(rawValue: row.key) {
                made.swatch = .assetClass(one)
            }
            if row.kindKey == "account" {
                made.route = .account(row.key, transaction: nil)
            } else if row.kindKey == "holding", let account = row.accountId {
                made.route = .holding(account: account, symbol: row.key)
            }
            made.anchor = AgentAnchor(
                label: "\(name.text) · By \(grouping.title.lowercased())",
                anchor: query.breakdown(by: grouping.rawValue, row: row.key))
            return made
        }
        guard let all = read.figures else { return made }
        var total = AnalysisRow<BreakdownColumn>(
            id: "total",
            [
                .name: HoldingCell("Total"), .start: figures.money(all.startValue),
                .added: added(all.moneyAdded, joined: all.joined), .gain: figures.gain(all.gain),
                .yourReturn: rate(all.yourReturn, reason: nil),
                .versus: versus(benchmark?.differencePoints, reason: nil, benchmark),
                .end: figures.money(all.endValue),
            ])
        total.isTotal = true
        made.append(total)
        return made
    }

    private func name(of row: Components.Schemas.PerfRowOut) -> HoldingCell {
        switch row.kindKey {
        case "account":
            HoldingCell(
                row.name,
                detail: LedgerDay(row.since ?? "").map {
                    "since \(values.month($0, short: true))"
                })
        case "holding": HoldingCell(row.key, detail: row.name == row.key ? nil : row.name)
        case "tax_treatment": HoldingCell(values.choice(.taxTreatment, row.key))
        case "asset_class": HoldingCell(values.choice(.assetClass, row.key))
        default: HoldingCell(row.name, tone: .secondary)
        }
    }

    private func added(_ added: String, joined: String?) -> HoldingCell {
        func words(_ money: Money) -> String {
            values.money(money, currency: currency, sign: .always)
        }
        let joining = Money(joined).flatMap { $0.isZero ? nil : $0 }.map {
            "\(words($0)) \($0.isNegative ? "left" : "joined")"
        }
        guard let added = Money(added), !added.isZero else {
            return joining.map { HoldingCell("", detail: $0, exact: "") } ?? .none()
        }
        return HoldingCell(words(added), detail: joining, tone: .secondary, exact: added.string)
    }

    private func rate(_ rate: PerfRate?, reason: String?) -> HoldingCell {
        guard let value = Money(rate?.value) else {
            return .none(values.reason(rate?.reason ?? reason))
        }
        return HoldingCell(
            values.rate(rate, short: true), tone: value.tone, exact: value.string,
            basis: values.basis(rate))
    }

    private func versus(_ text: String?, reason: String?, _ benchmark: PerfBenchmark?)
        -> HoldingCell
    {
        guard let benchmark else { return .none() }
        guard let points = Money(text) else {
            return .none(values.reason(reason ?? benchmark.reason))
        }
        return HoldingCell(values.points(text), tone: points.tone, exact: points.string)
    }
}
