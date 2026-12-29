import PurserAPI

typealias SellEstimate = Components.Schemas.SellEstimateOut

/// Which shares a sale would take.
public enum SellWay: String, CaseIterable, Sendable {
    case fifo, hifo, lifo, choose

    /// In a menu, where every word but a small one has a capital.
    public var title: String {
        switch self {
        case .fifo: "First Bought"
        case .hifo: "Highest Cost"
        case .lifo: "Last Bought"
        case .choose: "Choose Lots"
        }
    }

    /// As the web names it to the agent.
    var words: String {
        switch self {
        case .fifo: "First bought"
        case .hifo: "Highest cost"
        case .lifo: "Last bought"
        case .choose: "Lots named"
        }
    }
}

/// A sale the server is asked about: some shares, by a method or from named lots.
struct SaleAsked: Hashable, Sendable {
    struct Piece: Hashable, Sendable {
        let lot: String
        let quantity: String
    }

    let quantity: String
    let way: SellWay
    var pieces: [Piece] = []

    /// The name of the shares in no lot, in the place of a lot's.
    static let unallocated = "unallocated"
    /// The most lots a question about a sale can name.
    static let mostPieces = 50

    /// It names a method or the lots, never both.
    var body: [String: JSONValue] {
        var body: [String: JSONValue] = ["quantity": .string(quantity)]
        if way == .choose {
            body["lots"] = .array(
                pieces.map { ["lot_id": .string($0.lot), "quantity": .string($0.quantity)] })
        } else {
            body["method"] = .string(way.rawValue)
        }
        return body
    }
}

/// What the sheet says about a sale. Every figure is the server's.
struct SellWords {
    let currency: String
    let values: Values

    static let note =
        "An estimate at the latest price. It records nothing and does not work out tax."
    static let noHoldings = "No holdings in a taxable account."
    static let tooMany = "Name at most \(SaleAsked.mostPieces) lots in one estimate."
    static let notInLot = "Not in a lot"

    /// Why a sale of a holding cannot be estimated. Nil when it can.
    static func noEstimate(_ holding: TaxHolding) -> String? {
        // First, because the server counts none of the lots of such a holding.
        if holding.isOverCounted { return "Its lots hold more than the account reports" }
        return holding.positionId == nil || holding.lotCount == 0 ? "No lots" : nil
    }

    private func money(_ text: String?) -> String { values.money(Money(text), currency: currency) }

    /// What one share brings. Below 1 every place counts: $0.0075 is not $0.01.
    private func price(_ text: String) -> String {
        guard let price = Money(text), price < Self.one else { return money(text) }
        return values.coinPrice(price, currency: currency)
    }
    private static let one = Money("1")!

    // MARK: Shares

    /// Shares as they are sent: a number above zero, as an amount is typed here. Nil for anything
    /// else.
    func shares(_ typed: String) -> String? {
        // No sign and no currency: they are shares.
        guard typed.contains(where: \.isNumber),
            typed.allSatisfy({ $0.isNumber || $0.isWhitespace || ".,'’".contains($0) }),
            let amount = values.amount(typed, currency: currency), amount.isPositive,
            amount.decimalPlaces <= 10
        else { return nil }
        return amount.string
    }

    // MARK: The answer

    func tiles(_ found: SellEstimate) -> [ChartTile] {
        func gain(_ label: String, _ term: Components.Schemas.SellEstimateTermOut?) -> ChartTile {
            let gain = Money(term?.gain)
            return ChartTile(
                label: label, value: values.money(gain, currency: currency, sign: .always),
                tone: gain?.tone ?? .plain)
        }
        let terms = found.terms
        return [
            ChartTile(
                label: "Proceeds", value: money(found.proceeds),
                detail: found.price.map { "at \(price($0)) a share" }),
            gain("Short-term gain", terms?.short), gain("Long-term gain", terms?.long),
        ]
    }

    /// What the estimate leaves out, a sentence for each thing.
    func notes(_ found: SellEstimate, way: SellWay) -> [String] {
        func isSome(_ text: String) -> Bool { Money(text)?.isPositive ?? false }
        return [
            way != .choose && found.lotsOnly
                ? "\(values.quantity(found.notInLot)) of \(values.quantity(found.count)) "
                    + "\(found.symbol) shares are not in a lot. This estimate draws on lots only; "
                    + "a sale recorded in Purser names which shares it sells." : nil,
            isSome(found.beyondLots)
                ? "Only \(values.quantity(found.lotShares)) shares are in lots. The estimate "
                    + "covers those." : nil,
            isSome(found.fromTomorrow)
                ? "\(values.quantity(found.fromTomorrow)) shares are in lots captured today; a "
                    + "sale can draw on them from tomorrow." : nil,
            found.holdingsSource.value1 == .feed
                ? "Your broker's own lot method decides which shares a sale uses." : nil,
            found.reason?.value1 == .noPrice ? "No close yet: no proceeds or gain." : nil,
            found.noBasisLots > 0
                ? "\(values.count(found.noBasisLots, "lot has", "lots have")) no cost: left out "
                    + "of the gains." : nil,
        ].compactMap(\.self)
    }

    /// The lots it draws on, and the shares in no lot.
    func rows(_ found: SellEstimate) -> [TaxRow<TaxColumn>] {
        let figures = HoldingCells(currency: currency, benchmark: nil, values: values)
        var rows = found.lots.map { lot in
            TaxRow<TaxColumn>(
                id: lot.lotId,
                [
                    .bought: HoldingCell(
                        values.day(LedgerDay(lot.acquiredOn)), detail: lot.plan,
                        exact: lot.acquiredOn),
                    .shares: HoldingCell(
                        "\(values.quantity(lot.quantity)) of "
                            + values.quantity(lot.lotQuantityLeft), exact: lot.quantity),
                    .gain: figures.gain(lot.gain),
                    .term: HoldingCell(
                        lot.term.value1 == .long
                            ? "Long" : "Short · long from \(values.day(LedgerDay(lot.longFrom)))"),
                ])
        }
        if let rest = found.unallocated {
            rows.append(
                TaxRow(
                    id: SaleAsked.unallocated,
                    [
                        .bought: HoldingCell(Self.notInLot),
                        .shares: HoldingCell(values.quantity(rest.quantity), exact: rest.quantity),
                        .gain: HoldingCell("gain unknown", tone: .secondary, exact: ""),
                        .term: .none(),
                    ]))
        }
        return rows
    }

    /// The answer in one sentence, for VoiceOver.
    func summary(_ found: SellEstimate) -> String {
        guard found.terms != nil else {
            return "Estimate: no close yet, so no proceeds or gain."
        }
        let tiles = tiles(found)
        return "Proceeds \(tiles[0].value), short-term gain \(tiles[1].value), "
            + "long-term gain \(tiles[2].value)"
    }
}
