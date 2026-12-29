import Foundation

/// The audit log's codes in the web's words.
public enum AuditWords {
    public static let intro =
        "See what Purser returned to authorized integrations, what changed, and who granted "
        + "access. Purser cannot verify what an integration subsequently forwarded."
    public static let empty =
        "No recorded activity matches these filters. Try a wider date range or reset the filters. "
        + "This does not establish that no sharing occurred outside the retained history."
    public static let evidenceNote =
        "These filters require recorded response evidence. Historical entries without that "
        + "evidence cannot match them."
    public static let exportNote =
        "Exports include all matching retained entries, not just loaded rows."

    private static let fields = [
        "payee": "Merchant names", "description": "Descriptions", "amount": "Individual amounts",
        "external_ids": "External identifiers",
    ]

    private static let subjects = [
        "account": "Account information", "transaction": "Transactions", "holding": "Holdings",
        "forecast": "Cash-flow forecast", "networth": "Net worth", "series": "Financial series",
        "schedule": "Scheduled transactions",
        // Purser no longer has notes. This names entries from when it did.
        "memory": "Financial notes", "rule": "Rules", "suggestion": "Suggestions",
        "position": "Positions", "lot": "Tax lots", "award": "Equity awards",
        "api_token": "Access token", "auth": "Sign-in", "user": "User access",
        "config": "Settings", "system": "System", "event": "Events",
    ]

    /// `user.password_reset` is "User · password reset".
    static func words(_ code: String) -> String {
        let parts = code.split(separator: ".").map { part in
            part.split { "_-".contains($0) }.joined(separator: " ")
        }
        let words = parts.joined(separator: " · ")
        return words.isEmpty ? code : words.prefix(1).uppercased() + words.dropFirst()
    }

    static func subject(_ code: String) -> String { subjects[code] ?? words(code) }

    static func fieldList(_ codes: [String]) -> String {
        codes.map { fields[$0] ?? words($0) }.joined(separator: ", ")
    }

    /// A moment inside a value the app does not know the shape of.
    static func moment(_ value: JSONValue) -> Date? {
        guard case .string(let text) = value else { return nil }
        // The server writes microseconds here, and an offset in place of Z.
        let trimmed = text.replacing(/\.\d+/, with: "")
        return try? Date(trimmed, strategy: .iso8601)
    }
}

/// How one entry reads in the table.
public struct AuditLine: Sendable {
    /// The address of a sign-in, or the integration's name.
    public let who: String
    /// The name of the person behind the address. Nil when it says no more than the address.
    public let person: String?
    /// `Integration`, `Browser session`, `App session` or `System`.
    public let whoKind: String
    public let what: String
    /// How much of what, and the accounts it is about.
    public let data: String
    public let outcome: String
    /// `Privacy used`, `Identifiable`, `External ids included`.
    public let marks: [String]
    public let tone: Tone
    private let time: String

    public enum Tone: Sendable {
        case plain, warning, failure
    }

    /// `accountNames` are by ledger path.
    public init(_ entry: AuditEntry, accountNames: [String: String], values: Values) {
        (who, person, whoKind) = Self.who(entry.actor)
        what =
            entry.kind == "change"
            ? AuditWords.words(entry.action) : AuditWords.subject(entry.subject)
        data = Self.data(entry, accountNames)
        outcome = values.choice(.auditOutcome, entry.outcome)
        marks = Self.marks(entry)
        tone =
            switch entry.outcome {
            case "denied", "failed": .failure
            case "uncertain": .warning
            default: .plain
            }
        time = values.time(entry.at)
    }

    /// VoiceOver reads the entry as time, who, what and outcome.
    public var spoken: String {
        ([time, who] + [person].compactMap(\.self) + [whoKind.lowercased(), what, outcome] + marks
            + (data.isEmpty ? [] : [data])).joined(separator: ", ")
    }

    /// A sign-in's own name is `session:<how>:<email>`. It goes by the address: a provider may give
    /// two people the same name.
    static func who(_ actor: AuditEntry.Actor) -> (who: String, person: String?, kind: String) {
        switch actor.kind {
        case "api": return (actor.name, nil, "Integration")
        case "session":
            let parts = actor.name.split(separator: ":", maxSplits: 2).map(String.init)
            guard parts.count == 3, parts[0] == "session" else {
                return (actor.name, actor.userName, "Browser session")
            }
            let person = actor.userName.flatMap { $0 == parts[2] ? nil : $0 }
            let isBrowser = ["password", "oidc"].contains(parts[1])
            return (parts[2], person, isBrowser ? "Browser session" : "App session")
        default: return (actor.name, nil, "System")
        }
    }

    private static func data(_ entry: AuditEntry, _ names: [String: String]) -> String {
        guard let sharing = entry.sharing else {
            // A change has no answer to describe; what it changed says more.
            return entry.changes.map { AuditChange.list($0).map(\.field).joined(separator: ", ") }
                ?? (entry.kind == "change" ? "" : "Detailed sharing information was not recorded.")
        }
        var parts: [String] = []
        if let count = sharing.count { parts.append("\(count.formatted()) \(sharing.unit)") }
        if !sharing.dataTypes.isEmpty { parts.append(sharing.dataTypes.joined(separator: ", ")) }
        if !sharing.accounts.isEmpty {
            parts.append(sharing.accounts.map { names[$0] ?? $0 }.joined(separator: ", "))
        }
        return parts.joined(separator: " · ")
    }

    private static func marks(_ entry: AuditEntry) -> [String] {
        var marks: [String] = []
        if entry.privacy?.requested.isEmpty == false { marks.append("Privacy used") }
        if entry.privacy?.identifiable.isEmpty == false { marks.append("Identifiable") }
        if !entry.extraFields.isEmpty { marks.append("External ids included") }
        return marks
    }
}

/// One field an entry changed.
public struct AuditChange: Identifiable, Hashable, Sendable {
    public let field: String
    public let before: String
    public let after: String

    public var id: String { field }

    /// The fields that differ. A field that was not there, one without a value and one that did not
    /// change are three different things.
    static func list(_ recorded: JSONValue) -> [AuditChange] {
        func members(_ key: String) -> [String: JSONValue] {
            if case .object(let members)? = recorded[key] { members } else { [:] }
        }
        let (before, after) = (members("before"), members("after"))
        return Set(before.keys).union(after.keys).sorted().compactMap { key in
            guard before[key] != after[key] else { return nil }
            return AuditChange(
                field: AuditWords.words(key), before: show(before[key]), after: show(after[key]))
        }
    }

    static func show(_ value: JSONValue?) -> String {
        switch value {
        case nil: "Not present"
        case .null?: "Not set"
        case .string(let text)?: text
        case .bool(let value)?: value ? "Yes" : "No"
        case .array(let items)?: items.map(show).joined(separator: ", ")
        case let value?: value.json
        }
    }
}

extension JSONValue {
    /// As JSON, in lines when `isPretty`.
    func written(isPretty: Bool) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        if isPretty { encoder.outputFormatting.insert(.prettyPrinted) }
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    var json: String { written(isPretty: false) }
}
