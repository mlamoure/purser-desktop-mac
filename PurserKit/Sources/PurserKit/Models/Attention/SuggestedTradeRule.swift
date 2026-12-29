import Foundation
import PurserAPI

/// A recommended securities-trade rule being edited before its draft is created: the fields the web
/// edits (`TradeRuleCard` in `SuggestionCard.tsx`), and only what changed goes to the server.
public struct SuggestedTradeRule: Sendable {
    /// What the rule reads, as the server names it.
    public enum Field: String, CaseIterable, Sendable {
        case either = "payee_or_description"
        case payee
        case bankText = "description"

        public var words: String {
            switch self {
            case .either: "payee or bank text"
            case .payee: "payee"
            case .bankText: "bank text"
            }
        }
    }

    public enum Mode: String, CaseIterable, Sendable {
        case prefix, contains, equals

        public var words: String {
            switch self {
            case .prefix: "starts with"
            case .contains: "contains"
            case .equals: "is"
            }
        }
    }

    public enum Direction: String, CaseIterable, Sendable {
        case debit, credit
        /// The server keeps no direction then.
        case either = ""

        public var words: String {
            switch self {
            case .debit: "money out (buys)"
            case .credit: "money in (sells)"
            case .either: "either direction"
            }
        }
    }

    public var field: Field
    public var mode: Mode
    public var text: String
    public var direction: Direction
    /// The account whose rows it marks.
    public let account: String
    private let draft: JSONValue

    init(draft: JSONValue, account: String) {
        field = draft.text("match_field").flatMap(Field.init) ?? .either
        mode = draft.text("match_mode").flatMap(Mode.init) ?? .contains
        text = draft.text("match_text") ?? ""
        direction = draft.text("direction").flatMap(Direction.init) ?? .either
        self.account = account
        self.draft = draft
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// A rule without a text would mark every row.
    public var isReady: Bool { !trimmed.isEmpty }

    /// `payee or bank text starts with “You Bought”`
    var condition: String { "\(field.words) \(mode.words) “\(text)”" }

    /// The draft's fields the person changed, as the server takes them. Empty when none did.
    var edits: [String: JSONValue] {
        let opened = SuggestedTradeRule(draft: draft, account: account)
        var edits: [String: JSONValue] = [:]
        if field != opened.field { edits["match_field"] = .string(field.rawValue) }
        if mode != opened.mode { edits["match_mode"] = .string(mode.rawValue) }
        if trimmed != opened.text { edits["match_text"] = .string(trimmed) }
        if direction != opened.direction { edits["direction"] = .text(direction.rawValue) }
        return edits
    }
}

extension AttentionModel {
    /// A recommended securities-trade rule to edit. Nil for any other item.
    public func suggestedTradeRule(_ id: String) -> SuggestedTradeRule? {
        guard let card = card(id), card.kind == "trade_rule" else { return nil }
        return SuggestedTradeRule(
            draft: card.draft, account: accountName(card.draft.text("account")))
    }

    /// Creates the rule as a draft, with the edits. Without one it is accepted as it was shown.
    public func create(_ rule: SuggestedTradeRule, from id: String) async throws {
        try await accept(id, edits: rule.edits)
    }
}
