import Foundation

/// What a request changed: what the agent said it did, and what Purser recorded.
public struct AgentChanges: Hashable, Sendable, Decodable {
    /// A row, by what it is and its ID.
    public struct Key: Hashable, Sendable, Decodable {
        public let kind: String
        public let id: String
    }

    public struct Reported: Hashable, Sendable, Decodable {
        public let answerID: String
        public let kind: String
        public let id: String
        public let label: String?
        /// The agent named a row that is not there.
        public let isMissing: Bool
        public let note: String

        private enum CodingKeys: String, CodingKey {
            case kind, id, label, note
            case answerID = "answer_id"
            case isMissing = "not_found"
        }

        public var key: Key { Key(kind: kind, id: id) }
    }

    public struct Record: Hashable, Sendable, Decodable, Identifiable {
        struct Undo: Hashable, Sendable, Decodable { let tool: String }

        public let id: String
        public let at: Date
        public let kind: String
        public let rowID: String?
        public let action: String
        let before: [String: JSONValue]?
        let after: [String: JSONValue]?
        let undo: Undo?

        private enum CodingKeys: String, CodingKey {
            case at, action, before, after, undo
            case id = "audit_id"
            case kind = "entity_type"
            case rowID = "entity_id"
        }

        public var key: Key? { rowID.map { Key(kind: kind, id: $0) } }

        /// The fields that differ, by name.
        var changedFields: [String] {
            Set((before ?? [:]).keys).union((after ?? [:]).keys)
                .filter { before?[$0] != after?[$0] }.sorted()
        }
    }

    public let reported: [Reported]
    public let record: [Record]
    public let unreported: [Key]
    /// The agent held other requests at the same time.
    public let overlaps: Bool
    let countsByAnswer: [String: Int]
    /// Rows changed since the agent took the request it holds now.
    public let soFar: Int?

    private enum CodingKeys: String, CodingKey {
        case reported, record, unreported
        case overlaps = "overlap"
        case countsByAnswer = "answer_record_counts"
        case soFar = "active_record_count"
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        reported = try values.decode([Reported].self, forKey: .reported)
        record = try values.decode([Record].self, forKey: .record)
        unreported = try values.decode([Key].self, forKey: .unreported)
        overlaps = try values.decode(Bool.self, forKey: .overlaps)
        countsByAnswer =
            try values.decodeIfPresent([String: Int].self, forKey: .countsByAnswer) ?? [:]
        soFar = try values.decodeIfPresent(Int.self, forKey: .soFar)
    }

    /// What the agent reported with an answer, else what Purser recorded for it.
    public func count(ofAnswer id: String) -> Int {
        let said = reported.count { $0.answerID == id }
        return said > 0 ? said : countsByAnswer[id] ?? 0
    }

    public var total: Int { reported.isEmpty ? record.count : reported.count }

    /// Whether the read is from after this answer.
    func knows(_ answer: String) -> Bool {
        countsByAnswer[answer] != nil || reported.contains { $0.answerID == answer }
    }
}
