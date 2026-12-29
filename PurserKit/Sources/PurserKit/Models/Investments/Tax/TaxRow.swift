/// A line of one of the tax view's tables, or of the sheets it opens. A holding has its lots under it.
public struct TaxRow<Column: Hashable & Sendable>: Identifiable, Hashable, Sendable {
    public let id: String
    public var cells: [Column: HoldingCell]
    public var children: [TaxRow]?
    public var isTotal = false
    /// It counts for nothing here, or only says that something is on its way.
    public var isQuiet = false
    /// The holding it is of, whose page it opens.
    public var account: String?
    public var symbol: String?
    public var lot: String?
    /// The position whose lots are read when the row is opened.
    public var position: String?
    /// The holding has no lots, which a file from the broker can bring.
    public var needsLots = false
    /// A sale of the holding can be estimated.
    public var canEstimate = false
    public var anchor: AgentAnchor?

    init(id: String, _ cells: [Column: HoldingCell]) {
        self.id = id
        self.cells = cells
    }

    public var route: Route? {
        guard let account, let symbol else { return nil }
        return .holding(account: account, symbol: symbol)
    }
}

/// The columns of the tax view's tables and of What If I Sell. Each table has some of them.
public enum TaxColumn: String, CaseIterable, Sendable {
    case sold, holding, account, shares, proceeds, costBasis, value, gain, shortTerm, longTerm
    case lots, term, washSale, bought, longFrom

    public var title: String {
        switch self {
        case .sold: "Sold"
        case .holding: "Holding"
        case .account: "Account"
        case .shares: "Shares"
        case .proceeds: "Proceeds"
        case .costBasis: "Cost basis"
        case .value: "Value"
        case .gain: "Gain"
        case .shortTerm: "Short-term"
        case .longTerm: "Long-term"
        case .lots: "Lots"
        case .term: "Term"
        case .washSale: "Wash sale"
        case .bought: "Bought"
        case .longFrom: "Long-term from"
        }
    }
}

/// How what is not sold yet is listed, by the server's names.
public enum UnsoldView: String, CaseIterable, Codable, Sendable {
    case holding, lot, losses

    public var title: String {
        switch self {
        case .holding: "By Holding"
        case .lot: "By Lot"
        case .losses: "Losses Only"
        }
    }

    /// As the web names it in words.
    var words: String {
        switch self {
        case .holding: "By holding"
        case .lot: "By lot"
        case .losses: "Losses only"
        }
    }
}
