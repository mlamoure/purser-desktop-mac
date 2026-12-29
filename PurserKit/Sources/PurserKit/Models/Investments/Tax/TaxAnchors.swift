import PurserAPI

/// A part of the tax view, by the server's name.
enum TaxPart: String, Sendable {
    case sold, unsold, income, losses
    case turningLong = "turning_long"
    case soldTable = "sold_table"
    case unsoldTable = "unsold_table"
    case unsoldHolding = "unsold_holding"
}

/// What the agent is asked about here. An anchor names the scope, the year and what was picked, never
/// a figure: Purser reads the figures again when the question is sent.
enum TaxAnchor {
    static func view(
        _ scope: InvestmentScope, year: Int?, part: TaxPart? = nil, view: UnsoldView? = nil
    ) -> JSONValue {
        var anchor: [String: JSONValue] = ["kind": "tax_summary"]
        switch scope {
        case .all: break
        case .group(let group): anchor["group"] = .string(group)
        case .account(let account): anchor["account_id"] = .string(account)
        }
        if let year { anchor["year"] = .number(.init(year)) }
        if let part { anchor["part"] = .string(part.rawValue) }
        if let view { anchor["view"] = .string(view.rawValue) }
        return .object(anchor)
    }

    /// One holding of what is not sold yet: its account says more than the page's group.
    static func holding(account: String, symbol: String, year: Int?) -> JSONValue {
        view(.account(account), year: year, part: .unsoldHolding)
            .with(["symbol": .string(symbol)])
    }

    /// A sale is named by one identifier: what a lot gave, or else the sale itself.
    static func sale(_ sale: TaxSale, year: Int) -> JSONValue {
        var anchor: [String: JSONValue] = ["kind": "sale", "year": .number(.init(year))]
        if let lot = sale.dispositionId {
            anchor["disposition_id"] = .string(lot)
        } else {
            anchor["event_id"] = sale.eventId.map { .string($0) } ?? .null
        }
        return .object(anchor)
    }

    static func estimate(position: String, _ sale: SaleAsked) -> JSONValue {
        var anchor = sale.body
        anchor["kind"] = "sell_estimate"
        anchor["position_id"] = .string(position)
        return .object(anchor)
    }
}
