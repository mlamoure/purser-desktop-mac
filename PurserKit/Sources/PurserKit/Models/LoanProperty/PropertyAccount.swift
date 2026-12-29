import Foundation

/// A property as its own page reads it: `GET /accounts/{id}`.
public struct PropertyAccount: Decodable, Hashable, Sendable {
    public struct Asset: Decodable, Hashable, Sendable {
        public let kind: String
        public let acquired: LedgerDay?
        public let description: String?
        public let reminder: Int?
        public let lastValued: LedgerDay?
        public let isStale: Bool
        public let moneyPutIn: Money?
        public let gain: Money?

        enum CodingKeys: String, CodingKey {
            case kind, description, gain
            case acquired = "acquired_on"
            case reminder = "revalue_after_days"
            case lastValued = "last_valued"
            case isStale = "stale"
            case moneyPutIn = "money_put_in"
        }
    }

    public let id: String
    public let name: String
    public let currency: String
    public let balance: Money?
    public let closedAt: String?
    /// Nil for an account that is no property.
    public let asset: Asset?
    public let equity: Money?
    public let loans: [String]

    enum CodingKeys: String, CodingKey {
        case id, name, currency, balance, asset, equity
        case closedAt = "closed_at"
        case loans = "secured_loan_ids"
    }

    public var isClosed: Bool { closedAt != nil }
}

/// A loan as a property's page lists it.
public struct SecuredLoan: Decodable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let type: String
    public let currency: String
    public let balance: Money?
    public let securedBy: String?

    enum CodingKeys: String, CodingKey {
        case id, name, type, currency, balance
        case securedBy = "secured_by_id"
    }
}

// The web's words (`AssetPanel.tsx`).
extension PropertyAccount {
    /// `House · acquired Jul 1, 2021`, then its description, when it was last valued, and what it
    /// cost against what it is worth. Only what is known.
    public func facts(_ values: Values) -> [String] {
        guard let asset else { return [] }
        let kind = values.choice(.assetKind, asset.kind)
        var facts = [kind + (asset.acquired.map { " · acquired \(values.day($0))" } ?? "")]
        if let description = asset.description, !description.isEmpty { facts.append(description) }
        let valued =
            asset.lastValued.map { "Value last stated \(values.day($0))" }
            ?? "No value recorded yet"
        let reminder = asset.reminder.map { " · reminder after \(values.count($0, "day", "days"))" }
        facts.append(valued + (reminder ?? ""))
        if let putIn = asset.moneyPutIn, let gain = asset.gain {
            let signed = values.money(gain, currency: currency, sign: .always)
            facts.append(
                "Money put in \(values.money(putIn, currency: currency)) · "
                    + "\(gain.isNegative ? "Loss" : "Gain") \(signed)")
        }
        return facts
    }

    /// Only the server says that a value is old.
    public func staleWarning(_ values: Values) -> String? {
        guard let asset, asset.isStale else { return nil }
        let days = asset.reminder.map { values.count($0, "day", "days") } ?? "the reminder"
        return "This value is older than \(days). Record a new one."
    }

    /// `Equity $177,795.65 (value less the loan)`, for one that secures a loan.
    public func equityLine(_ values: Values) -> String? {
        guard !loans.isEmpty, let equity else { return nil }
        return "Equity \(values.money(equity, currency: currency)) (value less "
            + (loans.count == 1 ? "the loan" : "the loans") + " it secures)"
    }
}
