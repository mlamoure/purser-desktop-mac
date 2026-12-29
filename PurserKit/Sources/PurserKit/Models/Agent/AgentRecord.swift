import Foundation

/// Show What Changed: what the agent reported, and Purser's record before and after, in words.
public struct AgentRecord: Hashable, Sendable {
    /// A row the agent said it changed.
    public struct Report: Hashable, Sendable, Identifiable {
        public let id: Int
        public let label: String
        public let note: String
        /// Nil when the row was not found.
        public let reference: AgentReference?
    }

    /// One change Purser recorded.
    public struct Change: Hashable, Sendable, Identifiable {
        public struct Field: Hashable, Sendable, Identifiable {
            public let id: String
            public let name: String
            public let before: String
            public let after: String
        }

        public let id: String
        public let title: String
        /// The row's ID, where the agent gave no name for it.
        public let rowID: String?
        public let time: String
        public let fields: [Field]
        public let undo: String?
        public let isUnreported: Bool
        /// Set for a transaction, which has a register to open.
        public let transaction: AgentReference?
    }

    /// "Thread total · changed 2".
    public let total: String
    public let reports: [Report]
    public let changes: [Change]
    public let overlap: String?

    init(_ changes: AgentChanges, name: String, values: Values) {
        total =
            "Thread total · " + (changes.total > 0 ? "changed \(changes.total)" : "made no changes")
        overlap =
            changes.overlaps
            ? "\(name) worked on other requests at the same time. Some changes here may belong to "
                + "those requests." : nil
        reports = changes.reported.enumerated().map { index, item in
            let kind = AgentWords.field(item.kind)
            let label = item.label.map { values.agentLabel($0) } ?? kind
            return Report(
                id: index, label: item.isMissing ? "\(kind) · \(item.id) · not found" : label,
                note: item.note,
                reference: item.isMissing
                    ? nil : AgentReference(kind: item.kind, id: item.id, label: label))
        }
        let names = Dictionary(
            changes.reported.compactMap { item in item.label.map { (item.key, $0) } }
        ) { first, _ in first }
        let unreported = Set(changes.unreported)
        self.changes = changes.record.map { record in
            let label = record.key.flatMap { names[$0] }.map { values.agentLabel($0) }
            let kind = AgentWords.field(record.kind)
            let action = record.action.split(separator: ".").last.map(String.init) ?? ""
            let currency = (record.after?["currency"] ?? record.before?["currency"])?.stringValue
            func written(_ side: [String: JSONValue]?, _ field: String) -> String {
                values.recorded(side?[field], field: field, currency: currency)
            }
            return Change(
                id: record.id,
                title: "\(label ?? kind) · \(Values.plainWords(action).lowercased())",
                rowID: label == nil ? record.rowID : nil, time: values.time(record.at),
                fields: record.changedFields.map { field in
                    Change.Field(
                        id: field, name: AgentWords.field(field),
                        before: written(record.before, field), after: written(record.after, field))
                },
                undo: record.undo.map { AgentWords.undo($0.tool) },
                isUnreported: record.key.map(unreported.contains) ?? false,
                transaction: record.kind == "transaction"
                    ? record.rowID.map {
                        AgentReference(kind: "transaction", id: $0, label: label ?? kind)
                    } : nil)
        }
    }
}
