import PurserAPI

typealias AllocationRead = Components.Schemas.AllocationOut
typealias MixHistoryRead = Components.Schemas.AllocationHistoryOut

public enum MixColumn: String, CaseIterable, Sendable {
    case name, value, share, target, drift, from

    public var title: String {
        switch self {
        case .name: "Asset class"
        case .value: "Value"
        case .share: "Share"
        case .target: "Target"
        case .drift: "Drift"
        case .from: "From"
        }
    }

    /// There is something to show in it only with a target.
    public var needsTarget: Bool { self == .target || self == .drift }
}

/// How Where Each Class Sits is divided.
public enum LocationGrouping: String, CaseIterable, Sendable {
    case taxType = "tax_treatment"
    case group

    public var title: String {
        switch self {
        case .taxType: "By tax type"
        case .group: "By account group"
        }
    }
}

public enum LocationColumn: String, CaseIterable, Sendable {
    case name
    case taxable
    case taxDeferred = "tax_deferred"
    case taxFree = "tax_free"
    case brokerage, retirement, other, total

    public func title(_ values: Values) -> String {
        switch self {
        case .name: "Asset class"
        case .taxable, .taxDeferred, .taxFree: values.choice(.taxTreatment, rawValue)
        case .brokerage, .retirement, .other: values.choice(.investmentGroup, rawValue)
        case .total: "Total"
        }
    }
}

/// One part of a bar that is full: a class and how much of the bar it takes.
public struct MixSlice: Hashable, Identifiable, Sendable {
    public let assetClass: AssetClass
    /// From 0 to 1 of the width, for drawing only.
    public let width: Double
    /// `US stocks 47.9%`
    public let words: String
    public var id: AssetClass { assetClass }
}

/// Makes the rows and bars of the asset mix. Every figure in them is one the server sent.
struct MixTables {
    let query: InvestmentQuery
    let currency: String
    let values: Values

    private var figures: HoldingCells {
        HoldingCells(currency: currency, benchmark: nil, values: values)
    }

    // MARK: Bars

    /// Only a class with a share above nothing has a length: cash can be negative.
    private func slices(_ classes: [(name: String, share: String?)]) -> [MixSlice] {
        classes.compactMap { name, share in
            guard let one = AssetClass(rawValue: name), let part = Money(share), !part.isZero,
                !part.isNegative, part.decimal <= 100
            else { return nil }
            return MixSlice(
                assetClass: one, width: ChartGeometry.position(part.decimal, of: 100),
                words: "\(one.title(values)) \(values.plainPercent(share))")
        }
    }

    func bar(_ read: AllocationRead) -> [MixSlice] {
        slices(read.classes.map { ($0.key, $0.barShare) })
    }

    func targetBar(_ mix: [AssetClass: String]) -> [MixSlice] {
        slices(AssetClass.ofMixes.map { ($0.rawValue, mix[$0]) })
    }

    // MARK: Your asset mix

    func mix(_ read: AllocationRead) -> [AnalysisRow<MixColumn>] {
        guard !read.classes.isEmpty else { return [] }
        let whole = HoldingCell(values.percent("100", places: 1), exact: "100.0")
        var total = AnalysisRow<MixColumn>(
            id: "total",
            [
                .name: HoldingCell("Total"), .value: figures.money(read.total), .share: whole,
                .target: whole, .drift: HoldingCell(""), .from: HoldingCell(""),
            ])
        total.isTotal = true
        return read.classes.map(row) + [total]
    }

    private func share(_ text: String?) -> HoldingCell {
        text == nil ? .none() : HoldingCell(values.shareText(text), exact: text)
    }

    private func row(_ found: Components.Schemas.MixClassOut) -> AnalysisRow<MixColumn> {
        let key = found.key
        let title = values.choice(.assetClass, key)
        let value = figures.money(found.value)
        var row = AnalysisRow<MixColumn>(
            id: key,
            [
                .name: HoldingCell(title), .value: value, .share: share(found.share),
                .target: share(found.targetShare),
                .drift: HoldingCell(
                    values.drift(
                        points: found.driftPoints, value: found.driftValue, currency: currency),
                    exact: found.driftPoints ?? ""),
                .from: HoldingCell(
                    values.count(found.holdings, "holding", "holdings"), tone: .secondary),
            ])
        row.swatch = AssetClass(rawValue: key).map(ChartTone.assetClass)
        row.anchor = AgentAnchor(
            label: "\(title) · \(value.text)",
            anchor: query.allocation("mix", ["asset_class": .string(key)]))
        // A class that only the target names has nothing to open to.
        row.children =
            found.parts.isEmpty ? nil : found.parts.map { part($0, of: key) }
        return row
    }

    private func part(_ part: Components.Schemas.MixPartOut, of key: String)
        -> AnalysisRow<MixColumn>
    {
        var details: [String] = []
        if part.symbol == nil {
            details = ["in your accounts"]
        } else {
            if let name = part.name, name != part.symbol { details.append(name) }
            if let weight = Money(part.weight), weight.decimal < 100 {
                details.append("\(values.plainPercent(part.weight)) of it")
            }
        }
        var row = AnalysisRow<MixColumn>(
            id: "\(key):\(part.symbol ?? "")",
            [
                .name: HoldingCell(
                    part.symbol ?? "Cash",
                    detail: details.isEmpty ? nil : details.joined(separator: " · ")),
                .value: figures.money(part.value), .share: share(part.share),
                .target: HoldingCell(""), .drift: HoldingCell(""),
                .from: HoldingCell(source(of: part), tone: .secondary),
            ])
        guard let symbol = part.symbol else { return row }
        row.holding = ClassifiedHolding(symbol: symbol, name: part.name)
        if let account = part.accountId {
            row.route = .holding(account: account, symbol: symbol)
        }
        if key == AssetClass.unclassified.rawValue {
            row.anchor = Self.anchor(unclassified: symbol, query)
        }
        return row
    }

    private func source(of part: Components.Schemas.MixPartOut) -> String {
        if part.symbol == nil { return "account cash" }
        return switch part.source?.value1 {
        case .set: values.choice(.mixOrigin, part.origin?.value1?.rawValue ?? "manual")
        case .crypto: "crypto"
        case .cash: "account cash"
        case nil: "not classified"
        }
    }

    static func anchor(unclassified symbol: String, _ query: InvestmentQuery) -> AgentAnchor {
        AgentAnchor(
            label: "\(symbol) (unclassified)",
            anchor: query.allocation("unclassified", ["symbol": .string(symbol)]))
    }

    /// The stored mix of a holding, from the parts of it. Nil when none is stored.
    static func stored(_ symbol: String, in read: AllocationRead) -> [AssetClass: String]? {
        var mix: [AssetClass: String] = [:]
        for found in read.classes {
            guard let one = AssetClass(rawValue: found.key),
                let part = found.parts.first(where: {
                    $0.symbol == symbol && $0.source?.value1 == .set
                })
            else { continue }
            mix[one] = part.weight
        }
        return mix.isEmpty ? nil : mix
    }

    // MARK: Where each class sits

    /// The columns there are totals for.
    static func columns(_ read: AllocationRead, by grouping: LocationGrouping) -> [LocationColumn] {
        [.name] + totals(read, grouping).compactMap { LocationColumn(rawValue: $0.key) } + [.total]
    }

    private static func totals(_ read: AllocationRead, _ grouping: LocationGrouping)
        -> [Components.Schemas.LocationTotalOut]
    {
        read.location.totals.additionalProperties[grouping.rawValue] ?? []
    }

    func location(_ read: AllocationRead, by grouping: LocationGrouping)
        -> [AnalysisRow<LocationColumn>]
    {
        let rows = grouping == .taxType ? read.location.taxTreatment : read.location.group
        guard !rows.isEmpty else { return [] }
        let made = rows.map { found -> AnalysisRow<LocationColumn> in
            let key = found.key
            var cells: [LocationColumn: HoldingCell] = [
                .name: HoldingCell(values.choice(.assetClass, key)),
                // The mix may not name the class: that is no zero.
                .total: figures.money(read.classes.first { $0.key == key }?.value),
            ]
            for cell in found.cells {
                guard let column = LocationColumn(rawValue: cell.key) else { continue }
                let isNothing = Money(cell.value)?.isZero ?? true
                cells[column] =
                    isNothing
                    ? .none()
                    : HoldingCell(
                        figures.money(cell.value).text,
                        detail: cell.shareOfClass.map(values.shareText), exact: cell.value)
            }
            var row = AnalysisRow(id: key, cells)
            row.swatch = AssetClass(rawValue: key).map(ChartTone.assetClass)
            return row
        }
        var cells: [LocationColumn: HoldingCell] = [
            .name: HoldingCell("Total"), .total: figures.money(read.total),
        ]
        for total in Self.totals(read, grouping) {
            if let column = LocationColumn(rawValue: total.key) {
                cells[column] = figures.money(total.value)
            }
        }
        var total = AnalysisRow(id: "total", cells)
        total.isTotal = true
        return made + [total]
    }
}
