/// A column of the holdings, by the web's name for it.
public enum HoldingColumn: String, CaseIterable, Codable, Sendable {
    case shares, price
    case priceDate = "price_as_of"
    case value
    case costBasis = "cost_basis"
    case totalGain = "total_gain"
    case gainPercent = "gain_pct"
    case weight
    case shortTerm = "short_term"
    case longTerm = "long_term"
    case lots, added
    case periodGain = "period_gain"
    case paidOut = "paid_out"
    case yourReturn = "return"
    case versusBenchmark = "vs_benchmark"

    public var title: String {
        switch self {
        case .shares: "Shares"
        case .price: "Price"
        case .priceDate: "Price date"
        case .value: "Value"
        case .costBasis: "Cost basis"
        case .totalGain: "Total gain"
        case .gainPercent: "Total gain %"
        case .weight: "Weight"
        case .shortTerm: "Short-term"
        case .longTerm: "Long-term"
        case .lots: "Lots"
        case .added: "You added"
        case .periodGain: "Gain"
        case .paidOut: "Paid out"
        case .yourReturn: "Your return"
        case .versusBenchmark: "vs benchmark"
        }
    }

    /// Its figures are those of a period, which the server is then asked for.
    public var needsPeriod: Bool {
        switch self {
        case .added, .periodGain, .paidOut, .yourReturn, .versusBenchmark: true
        default: false
        }
    }
}

/// The columns that go together.
public enum HoldingColumnSet: String, CaseIterable, Sendable {
    case simple, performance, tax

    public var title: String {
        switch self {
        case .simple: "Simple"
        case .performance: "Performance"
        case .tax: "Tax"
        }
    }

    public var columns: [HoldingColumn] {
        switch self {
        case .simple: [.shares, .price, .value, .totalGain, .weight]
        case .performance: [.value, .added, .periodGain, .yourReturn, .versusBenchmark]
        case .tax: [.shares, .costBasis, .value, .shortTerm, .longTerm]
        }
    }

    /// The set with exactly these columns, in whatever order they stand. Nil for the person's own
    /// choice.
    public static func of(_ columns: Set<HoldingColumn>) -> HoldingColumnSet? {
        allCases.first { Set($0.columns) == columns }
    }
}

/// How the holdings are put together.
public enum HoldingsGrouping: String, CaseIterable, Codable, Sendable {
    case account, holding
    case taxType = "tax_treatment"
    case assetClass = "asset_class"

    public var title: String {
        switch self {
        case .account: "Account"
        case .holding: "Holding"
        case .taxType: "Tax type"
        case .assetClass: "Asset class"
        }
    }
}
