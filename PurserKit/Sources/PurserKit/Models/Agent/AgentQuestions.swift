import Foundation

/// The questions the server suggests for a kind of item. They fill the text; they never send.
public struct AgentQuestions: Hashable, Sendable, Decodable {
    struct Set: Hashable, Sendable, Decodable {
        var question: [String]
        var change: [String]

        private enum CodingKeys: CodingKey { case question, change }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            question = try values.decodeIfPresent([String].self, forKey: .question) ?? []
            change = try values.decodeIfPresent([String].self, forKey: .change) ?? []
        }
    }

    private let sets: [String: Set]

    public init(from decoder: any Decoder) throws {
        sets = try [String: Set](from: decoder)
    }

    public func suggestions(_ mode: AgentMode, for items: [AgentAnchor]) -> [String] {
        guard let first = items.first else { return [] }
        let set =
            if items.count > 1 {
                sets["many"]
            } else {
                first.variant.flatMap { sets["\(first.kind).\($0)"] } ?? sets[first.kind]
            }
        return (mode == .question ? set?.question : set?.change) ?? []
    }
}

extension AgentAnchor {
    /// An item as a thread holds it.
    init(server anchor: JSONValue) {
        let title = anchor["label"]?.stringValue ?? anchor["title"]?.stringValue
        self.init(
            label: title ?? Values.plainWords(anchor["kind"]?.stringValue ?? "item"),
            anchor: anchor)
    }

    /// The page itself, for a question about nothing in particular on it.
    /// `filters` say which rows a list shows, in the web's names.
    public static func page(
        _ route: Route, title: String, filters: JSONValue? = nil
    ) -> AgentAnchor {
        var anchor: [String: JSONValue] = [
            "kind": "page", "route": .string(route.webPage), "title": .string(title),
        ]
        anchor["filters"] = filters
        return AgentAnchor(label: title, anchor: .object(anchor))
    }

    public var kind: String { anchor["kind"]?.stringValue ?? "" }

    /// What the server is sent: with the name the person saw, and without a null, which it would
    /// refuse.
    var sent: JSONValue {
        guard case .object(var members) = anchor else { return anchor }
        members = members.filter { $0.value != .null }
        if kind != "page", members["label"] == nil { members["label"] = .string(label) }
        return .object(members)
    }

    /// What tells two questions about one kind of item apart.
    fileprivate var variant: String? {
        switch kind {
        case "chart": anchor["chart"]?.stringValue
        case "allocation": anchor["view"]?.stringValue
        case "tax_summary": anchor["part"]?.stringValue
        case "sale": anchor["disposition_id"]?.stringValue == nil ? "no_lot" : nil
        case "lot": anchor["lot_id"]?.stringValue == nil ? "not_in_a_lot" : nil
        default: nil
        }
    }
}
