import Foundation

/// One page of `GET /transactions/{id}/history`: who made a row, and what changed since.
///
/// The server decides what this person may see; the words follow from what it sent.
public struct TransactionHistory: Decodable, Sendable {
    public struct Actor: Decodable, Sendable {
        struct User: Decodable, Sendable {
            let name: String
            let isYou: Bool

            enum CodingKeys: String, CodingKey {
                case name
                case isYou = "is_you"
            }
        }
        struct Token: Decodable, Sendable {
            let name: String
            let revokedAt: Date?

            enum CodingKeys: String, CodingKey {
                case name
                case revokedAt = "revoked_at"
            }
        }

        let kind: String
        let isYou: Bool
        let user: User?
        let token: Token?

        enum CodingKeys: String, CodingKey {
            case kind, user, token
            case isYou = "is_you"
        }

        /// `You`, `my-agent (Alex's)`, `Another person's API token`.
        var name: String {
            switch kind {
            case "purser": return "Purser"
            case "person": return isYou ? "You" : user?.name ?? "Another person"
            default:
                if let token {
                    guard let user, !user.isYou else { return token.name }
                    return "\(token.name) (\(user.name)'s)"
                }
                return user.map { "An API token of \($0.name)'s" } ?? "Another person's API token"
            }
        }
    }

    public struct Created: Decodable, Sendable {
        struct Feed: Decodable, Sendable {
            let provider: String
            let connection: String?
            let syncedAt: Date

            enum CodingKeys: String, CodingKey {
                case provider, connection
                case syncedAt = "synced_at"
            }
        }
        struct File: Decodable, Sendable {
            let format: String
            let importedAt: Date

            enum CodingKeys: String, CodingKey {
                case format
                case importedAt = "imported_at"
            }
        }
        struct Maker: Decodable, Sendable { let label: String }

        let at: Date
        let source: String
        let actor: Actor?
        let channel: String?
        let feed: Feed?
        let file: File?
        let purser: Maker?
        let bankText: String?

        enum CodingKeys: String, CodingKey {
            case at, source, actor, channel, feed, file, purser
            case bankText = "bank_text"
        }
    }

    public struct Change: Decodable, Sendable {
        let at: Date
        let label: String
        let detail: String?
        let actor: Actor
        let channel: String?
        /// Names the request in the Audit Log.
        let requestID: String?

        enum CodingKeys: String, CodingKey {
            case at, label, detail, actor, channel
            case requestID = "request_id"
        }
    }

    public let created: Created?
    public let changes: [Change]
    public let nextCursor: String?
    public let retentionDays: Int
    public let mayBeIncomplete: Bool
    /// Whether this person may read the Audit Log.
    let canOpenAuditLog: Bool?

    enum CodingKeys: String, CodingKey {
        case created, changes
        case nextCursor = "next_cursor"
        case retentionDays = "retention_days"
        case mayBeIncomplete = "may_be_incomplete"
        case canOpenAuditLog = "can_open_audit_log"
    }

    /// The newest page, or the one after `cursor`.
    public static func request(_ id: String, after cursor: String? = nil) -> APIRequest {
        .get("/transactions/\(id)/history", query: cursor.map { [("cursor", $0)] } ?? [])
    }

    // MARK: In words

    /// Who made the row, how, when, and the text it came with.
    public struct Origin: Hashable, Sendable {
        public enum Kind: Sendable { case person, token, bank, file, purser, unknown }

        public let kind: Kind
        public let who: String
        public let how: String?
        public let when: String?
        /// `Bank text`, `Imported text` or `Text entered`, with the text.
        public let text: String?
    }

    public struct Step: Hashable, Sendable {
        public let label: String
        public let detail: String?
        /// `You · Purser UI`
        public let by: String
        public let when: String
        /// The request that made the change, for who may read the Audit Log.
        public let auditRequest: String?
    }

    public func origin(_ values: Values) -> Origin {
        guard let created else {
            return Origin(
                kind: .unknown, who: "Not known",
                how: "Corrected more times than its history follows back", when: nil, text: nil)
        }
        return created.origin(values)
    }

    public func steps(_ values: Values) -> [Step] {
        changes.map { change in
            let isToken = change.actor.kind == "api_token" && change.actor.token != nil
            return Step(
                label: change.label, detail: change.detail,
                by: Self.joined([
                    change.actor.name, isToken ? "API token" : nil,
                    Self.channel(change.channel, values),
                ]) ?? change.actor.name, when: values.time(change.at),
                auditRequest: canOpenAuditLog == true ? change.requestID : nil)
        }
    }

    /// What stands in the place of changes when there are none.
    public var noChanges: String {
        mayBeIncomplete
            ? "No changes in the last \(retentionDays) days." : "No changes since it was created."
    }

    public var retentionNote: String? {
        mayBeIncomplete
            ? "Changes are kept for \(retentionDays) days. Older ones are not shown." : nil
    }

    fileprivate static func channel(_ code: String?, _ values: Values) -> String? {
        code.map { values.choice(.historyChannel, $0) }
    }

    fileprivate static func joined(_ parts: [String?]) -> String? {
        let parts = parts.compactMap { $0?.nonblank }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

extension TransactionHistory.Created {
    fileprivate func origin(_ values: Values) -> TransactionHistory.Origin {
        func origin(
            _ kind: TransactionHistory.Origin.Kind, _ who: String, _ how: [String?],
            when: String? = nil, text label: String? = nil
        ) -> TransactionHistory.Origin {
            TransactionHistory.Origin(
                kind: kind, who: who, how: TransactionHistory.joined(how),
                when: when ?? values.time(at),
                text: label.flatMap { label in bankText?.nonblank.map { "\(label): \($0)" } })
        }
        switch source {
        case "person":
            return origin(
                .person, actor?.name ?? "Another person", ["Signed in to the Purser UI"],
                text: "Text entered")
        case "api_token":
            let token = actor?.token.map { token in
                token.revokedAt.map { "API token, revoked \(revoked($0, values))" } ?? "API token"
            }
            return origin(
                .token, actor?.name ?? "Another person's API token",
                [token, TransactionHistory.channel(channel, values)], text: "Text entered")
        case "bank_feed":
            return origin(
                .bank, "From the bank feed",
                [feed?.connection, feed.map { values.choice(.bankProvider, $0.provider) }],
                when: "Synced \(values.time(feed?.syncedAt ?? at))", text: "Bank text")
        case "file_import":
            return origin(
                .file, "From a file import",
                [
                    file.map { Self.format($0.format, values) },
                    actor.map { "imported by \($0.name)" },
                ],
                when: values.time(file?.importedAt ?? at), text: "Imported text")
        default:
            return origin(
                .purser, "Purser", [purser?.label, actor.map { "started by \($0.name)" }])
        }
    }

    private func revoked(_ moment: Date, _ values: Values) -> String {
        values.day(LedgerDay(moment, in: values.timeZone))
    }

    /// A format this release does not know is an abbreviation too.
    private static func format(_ code: String, _ values: Values) -> String {
        ChoiceKind.fileFormat.words.first { $0.code == code }?.words ?? code.uppercased()
    }
}
