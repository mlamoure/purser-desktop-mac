/// What a holding is made of, in the order the classes are listed and drawn.
public enum AssetClass: String, CaseIterable, Codable, Sendable {
    case usStocks = "us_stocks"
    case internationalStocks = "international_stocks"
    case bonds, cash
    case realEstate = "real_estate"
    case commodities, crypto, other
    case unclassified

    /// Those a mix or a target can name.
    public static let ofMixes = allCases.filter { $0 != .unclassified }

    public func title(_ values: Values) -> String { values.choice(.assetClass, rawValue) }
}
