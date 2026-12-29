import PurserKit

/// The symbol of an account's type, or of what an asset is. Its name is in
/// `Values.accountTypeName`.
enum AccountSymbols {
    static func name(type: String, assetKind: String? = nil) -> String {
        switch type {
        case "checking": "building.columns"
        case "savings": "dollarsign.bank.building"
        case "cash": "banknote"
        case "credit_card": "creditcard"
        case "brokerage": "chart.line.uptrend.xyaxis"
        case "loan": "percent"
        case "property": asset(assetKind)
        default: "wallet.bifold"
        }
    }

    static func asset(_ kind: String?) -> String {
        switch kind {
        case "house": "house"
        case "land": "map"
        case "car": "car"
        case "boat": "sailboat"
        case "rv": "bus"
        case "jewelry": "diamond"
        case "art": "paintpalette"
        case "equipment": "wrench.and.screwdriver"
        default: "shippingbox"
        }
    }
}
