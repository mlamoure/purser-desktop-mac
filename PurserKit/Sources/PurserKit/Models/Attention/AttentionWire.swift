import Foundation
import PurserAPI

/// The answers the page reads by hand: where a newer server may add a type, a level or a kind,
/// which the generated types would refuse, and where a draft is any object.
struct AttentionSummary: Decodable, Sendable {
    struct Level: Decodable, Sendable {
        let key: String
        let title: String
        let count: Int
        let counted: Int
    }

    struct Kind: Decodable, Sendable {
        let kind: String
        let count: Int
    }

    struct Entry: Decodable, Sendable {
        let key: String
        let title: String
        let help: String
        let level: String
        let count: Int
        let counted: Int
        let kinds: [Kind]
        let legacyKeys: [String]

        private enum CodingKeys: String, CodingKey {
            case key, title, help, level, count, counted, kinds
            case legacyKeys = "legacy_keys"
        }

        func has(_ kind: String) -> Bool { kinds.contains { $0.kind == kind } }
    }

    let counted: Int
    let uncategorizedDays: Int
    let levels: [Level]
    let types: [Entry]

    private enum CodingKeys: String, CodingKey {
        case counted, levels, types
        case uncategorizedDays = "uncategorized_days"
    }

    /// The type a link names: its key, or one from before the types had their own.
    func type(_ key: String) -> Entry? {
        types.first { $0.key == key } ?? types.first { $0.legacyKeys.contains(key) }
    }
}

/// A card of `GET /suggestions`. What its draft holds goes by its kind.
struct Suggestion: Decodable, Hashable, Sendable {
    let id: String
    let kind: String
    let source: String
    let confidence: String?
    let headline: String
    let draft: JSONValue
    let evidenceSummary: JSONValue
    let evidence: JSONValue?
    let seenCount: Int

    private enum CodingKeys: String, CodingKey {
        case id, kind, source, confidence, headline, draft, evidence
        case evidenceSummary = "evidence_summary"
        case seenCount = "seen_count"
    }
}

/// A decision's answer: what the page shows of it.
struct Decision: Decodable, Sendable {
    struct Match: Decodable, Sendable {
        let bankText: Components.Schemas.MatchBankTextOut?

        private enum CodingKeys: String, CodingKey { case bankText = "bank_text" }
    }

    struct Rule: Decodable, Sendable { let id: String }

    let match: Match?
    let amountMatchOffer: Components.Schemas.AmountMatchOfferOut?
    let priceChangeOffer: Components.Schemas.PriceChangeOfferOut?
    let rule: Rule?
    let projectedMatches: Int?

    private enum CodingKeys: String, CodingKey {
        case match, rule
        case amountMatchOffer = "amount_match_offer"
        case priceChangeOffer = "price_change_offer"
        case projectedMatches = "projected_matches"
    }
}

extension JSONValue {
    func text(_ key: String) -> String? {
        guard let text = self[key]?.stringValue, !text.isEmpty else { return nil }
        return text
    }

    func money(_ key: String) -> Money? { text(key).flatMap { Money($0) } }
    func day(_ key: String) -> LedgerDay? { text(key).flatMap(LedgerDay.init) }
    func list(_ key: String) -> [JSONValue] { self[key]?.elements ?? [] }
    func flag(_ key: String) -> Bool { self[key] == .bool(true) }

    func number(_ key: String) -> Int? {
        guard case .number(let value)? = self[key] else { return nil }
        return NSDecimalNumber(decimal: value).intValue
    }
}

extension AttentionSummary.Entry {
    /// How the type's items are read and shown. A type a newer server adds shows its heading.
    enum Body: Hashable {
        case bills, entries, review, otherUncategorized, done, connections, closedRules, merges
        case prices, suggestions, none
    }

    var body: Body {
        switch key {
        case "late_bills": .bills
        case "unmatched_entries": .entries
        case "uncategorized", "reconciliation_adjustments": .review
        case "uncategorized_other": .otherUncategorized
        case "confirmed_automatically": .done
        case "bank_connections": .connections
        case "rules_to_closed_accounts": .closedRules
        case "split_entries": .merges
        case "stale_prices": .prices
        default: kinds.contains { Suggestion.kinds.contains($0.kind) } ? .suggestions : .none
        }
    }
}

extension Suggestion {
    /// The kinds this app has an item for.
    static let kinds: Set = [
        "match", "transfer_pair", "split", "schedule", "trade_rule", "sign_change",
        "split_backing",
    ]
}
