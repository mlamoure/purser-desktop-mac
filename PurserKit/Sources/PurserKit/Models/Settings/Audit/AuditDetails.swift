import Foundation

/// Everything the detail area says about one entry, in the web's order and words.
public struct AuditDetails: Sendable {
    public struct Section: Identifiable, Hashable, Sendable {
        public let title: String
        public let lines: [String]

        public var id: String { title }
    }

    public let sections: [Section]
    public let changes: [AuditChange]
    /// Behind Technical Details.
    public let technical: [String]
    /// What was recorded beside it, as JSON.
    public let recorded: String

    public init(_ entry: AuditEntry, accountNames names: [String: String], values: Values) {
        sections = [
            Section(title: "Recipient / actor", lines: Self.actor(entry)),
            Section(
                title: "Authorization at the time", lines: Self.authorization(entry, values)),
            Section(title: "Response contents", lines: Self.contents(entry)),
            Section(title: "Coverage", lines: Self.coverage(entry, names, values)),
            Section(title: "Privacy", lines: Self.privacy(entry)),
            Section(title: "Outcome and evidence", lines: Self.evidence(entry, values)),
        ].filter { !$0.lines.isEmpty }
        changes = entry.changes.map(AuditChange.list) ?? []
        technical =
            [
                "\(entry.action) · \(entry.channel ?? "channel not recorded")",
                "Event: \(entry.id)",
                "Credential: \(entry.actor.tokenID ?? "none")",
                "Integration: \(entry.actor.integrationID ?? "not recorded")",
            ]
            + (entry.sharing.flatMap { $0.fields.isEmpty ? nil : $0.fields }
                .map { ["Observed field paths: \($0.joined(separator: ", "))"] } ?? [])
        recorded = entry.technical?.written(isPretty: true) ?? ""
    }

    private static func actor(_ entry: AuditEntry) -> [String] {
        let (who, person, kind) = AuditLine.who(entry.actor)
        var lines = [who]
        if entry.isIntegration {
            lines[0] += entry.actor.userName.map { " · acting for \($0)" } ?? ""
        } else {
            lines += [person.map { "Name: \($0)" }, kind].compactMap(\.self)
        }
        if !entry.actor.isRecorded {
            lines.append("Current credential label; historical identity was not captured.")
        }
        return lines
    }

    private static func authorization(_ entry: AuditEntry, _ values: Values) -> [String] {
        let actor = entry.actor
        let scopes = actor.scopes.joined(separator: ", ")
        var lines = [
            actor.isRecorded
                ? (scopes.isEmpty ? "No credential permissions recorded" : scopes)
                : "Historical permissions were not recorded."
        ]
        let grant = actor.authorization.flatMap { $0 == .null ? nil : $0 }
        if let by = grant?["granted_by"].flatMap(text),
            let at = grant?["granted_at"].flatMap(AuditWords.moment)
        {
            lines.append("Access granted by \(by) on \(values.time(at)).")
        } else {
            lines.append("Original access grant was not recorded.")
        }
        if grant != nil {
            lines.append(
                "This authorizes the integration; it is not approval of each request.")
        }
        return lines
    }

    private static func contents(_ entry: AuditEntry) -> [String] {
        guard let sharing = entry.sharing else {
            return ["Detailed sharing information was not recorded."]
        }
        var lines: [String] = []
        if !sharing.dataTypes.isEmpty { lines.append(sharing.dataTypes.joined(separator: ", ")) }
        if let count = sharing.count {
            lines.append("\(count.formatted()) \(sharing.unit) returned")
        }
        if sharing.isPartial {
            lines.append("Partial field inventory; additional text or fields may be present.")
        }
        if sharing.hasMore {
            lines.append(
                "This response was paginated or truncated. Other pages require separate requests.")
        }
        return lines
    }

    private static func coverage(
        _ entry: AuditEntry, _ names: [String: String], _ values: Values
    ) -> [String] {
        guard let sharing = entry.sharing else { return [] }
        func list(_ paths: [String]) -> String {
            paths.map { names[$0] ?? $0 }.joined(separator: ", ")
        }
        func day(_ text: String) -> String { LedgerDay(text).map { values.day($0) } ?? text }
        var lines: [String] = []
        if !sharing.accounts.isEmpty {
            lines.append("Accounts in response: \(list(sharing.accounts))")
        }
        if !sharing.requestedAccounts.isEmpty {
            lines.append("Requested accounts: \(list(sharing.requestedAccounts))")
        }
        if let from = sharing.dates?["from"], let to = sharing.dates?["to"] {
            lines.append("Dates in response: \(day(from)) to \(day(to))")
        }
        for (key, value) in sharing.requestedCoverage.sorted(by: { $0.key < $1.key }) {
            lines.append("Requested \(AuditWords.words(key).lowercased()): \(day(value))")
        }
        return lines
    }

    private static func privacy(_ entry: AuditEntry) -> [String] {
        var lines: [String] = []
        let privacy = entry.privacy
        if let requested = privacy?.requested, !requested.isEmpty {
            lines.append(
                "Privacy requested: the caller asked to leave out "
                    + AuditWords.fieldList(requested).lowercased() + ".")
        }
        let withheld = privacy?.withheld ?? entry.sharing?.withheld ?? []
        if !withheld.isEmpty {
            lines.append("Withheld from this answer: \(AuditWords.fieldList(withheld))")
        }
        if let identifiable = privacy?.identifiable, !identifiable.isEmpty {
            lines.append("Identifiable data returned: \(AuditWords.fieldList(identifiable))")
        }
        if let privacy, privacy.requested.isEmpty, privacy.identifiable.isEmpty,
            ["shared", "empty"].contains(entry.outcome)
        {
            lines.append(
                "No merchant names, descriptions or individual amounts were returned.")
        }
        if !entry.extraFields.isEmpty {
            lines.append("Included on request: \(AuditWords.fieldList(entry.extraFields))")
        }
        if !entry.requestedExtra.isEmpty {
            lines.append(
                "Additional fields requested: \(AuditWords.fieldList(entry.requestedExtra)). A "
                    + "request does not prove those fields were returned.")
        }
        return lines
    }

    private static func evidence(_ entry: AuditEntry, _ values: Values) -> [String] {
        let point =
            switch entry.completion {
            case nil: "Completion point not recorded"
            case "http_send"?: "HTTP response completion"
            case "events_webhook"?: "Event webhook accepted by the receiver"
            default: "MCP result returned to the transport"
            }
        return [
            values.choice(.auditOutcome, entry.outcome), values.time(entry.at),
            "\(point). Downstream receipt or forwarding is not verified.",
        ]
    }

    private static func text(_ value: JSONValue) -> String? {
        if case .string(let text) = value { text } else { nil }
    }
}
