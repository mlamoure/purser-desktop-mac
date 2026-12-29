import Foundation
import PurserAPI

/// What is left of setting Purser up, for an administrator: "Finish setting up" while a step is
/// open, and afterwards the bank accounts that no Purser account receives.
public struct SetupSteps: Hashable, Sendable {
    public struct Step: Hashable, Sendable, Identifiable {
        public enum Kind: String, Hashable, Sendable { case key, feed, map, agent }

        public let kind: Kind
        public let title: String
        /// Why it is open.
        public let detail: String
        /// The button that leads to where it is done.
        public let action: String
        public let isDone: Bool

        public var id: Kind { kind }
    }

    /// A bank account that waits to be mapped or ignored.
    public struct NewAccount: Hashable, Sendable, Identifiable {
        let connection: String
        /// The bank's own id of it.
        let externalID: String
        public let name: String
        public let bank: String?

        /// Names it in the Connections pane, also where two connections bring the same account.
        public var id: String { "\(connection)/\(externalID)" }
    }

    /// A step whose read failed is left out rather than guessed.
    public private(set) var steps: [Step] = []
    /// Bank accounts to map or ignore, once the first one is mapped.
    public private(set) var newAccounts: [NewAccount] = []
    /// The first bank account that waits, by the bank's id: where Map Accounts… leads.
    public private(set) var firstToMap: String?

    public var isFinished: Bool { steps.allSatisfy(\.isDone) }

    static let empty = SetupSteps()

    // MARK: Reads

    /// Only what the steps ask of each answer.
    struct Config: Decodable, Sendable {
        struct Encryption: Decodable, Sendable {
            let keyAcknowledgedAt: String?

            enum CodingKeys: String, CodingKey { case keyAcknowledgedAt = "key_acknowledged_at" }
        }
        let encryption: Encryption
    }

    struct Token: Decodable, Sendable {
        let kind: String
    }

    struct BankAccount: Decodable, Sendable {
        /// The connection it was read from, which the answer itself does not name.
        var connection = ""
        let externalID: String
        var name: String?
        var org: String?
        var mappedAccountID: String?
        var ignored: Bool?

        enum CodingKeys: String, CodingKey {
            case name, org, ignored
            case externalID = "external_id"
            case mappedAccountID = "mapped_account_id"
        }

        /// "Checking (Harbor Bank)"
        var label: String { (name ?? externalID) + (org.map { " (\($0))" } ?? "") }
    }

    /// The answers. Nil is a read that failed.
    struct Answers: Sendable {
        var config: Config?
        var tokens: [Token]?
        /// The bank accounts of each connection that has brought any, or nil where that failed.
        /// Empty without a connection.
        var connections: [[BankAccount]?]?
    }

    private init() {}

    init(_ answers: Answers) {
        if let config = answers.config {
            steps.append(
                Step(
                    kind: .key, title: "Record your encryption key",
                    detail: "Nobody has confirmed saving this instance's encryption key. "
                        + "Without it a restored backup cannot be read.",
                    action: "Show and Record the Key…",
                    isDone: config.encryption.keyAcknowledgedAt != nil))
        }
        if let connections = answers.connections {
            steps.append(
                Step(
                    kind: .feed, title: "Connect a SimpleFIN bank feed (optional)",
                    detail: "No bank feed is connected, so nothing imports on its own.",
                    action: "Connect a Feed…", isDone: !connections.isEmpty))
            // A failed read is never "nothing waits".
            if !connections.contains(where: { $0 == nil }) {
                add(connections.compactMap(\.self).flatMap(\.self))
            }
        }
        if let tokens = answers.tokens {
            steps.append(
                Step(
                    kind: .agent, title: "Connect your AI agent",
                    detail: "No agent token exists yet, so no agent can read or write this ledger.",
                    action: "Create a Token…", isDone: tokens.contains { $0.kind == "api" }))
        }
    }

    private mutating func add(_ accounts: [BankAccount]) {
        let isMapped = accounts.contains { $0.mappedAccountID != nil }
        let unmapped = accounts.filter { $0.mappedAccountID == nil && $0.ignored != true }
        firstToMap = unmapped.first?.externalID
        let waiting = unmapped.map(\.label)
        if isMapped {
            newAccounts = unmapped.map {
                NewAccount(
                    connection: $0.connection, externalID: $0.externalID,
                    name: $0.name ?? $0.externalID, bank: $0.org)
            }
        }
        // Open until one is mapped. Left out while the bank has brought no account.
        guard isMapped == waiting.isEmpty else { return }
        steps.append(
            Step(
                kind: .map, title: "Map your bank accounts",
                detail: "Not in Purser yet: \(Self.names(waiting)). "
                    + "Map each to a Purser account, or ignore it.",
                action: "Map Accounts…", isDone: waiting.isEmpty))
    }

    // MARK: Words

    /// "A (Bank), B (Bank), C (Bank) and 2 more"
    static func names(_ accounts: [String]) -> String {
        let more = accounts.count - 3
        return accounts.prefix(3).joined(separator: ", ")
            + (more > 0 ? " and \(more.formatted()) more" : "")
    }

    /// "2 bank accounts not in Purser yet", and why that matters. Nil without any.
    public var newAccountsWords: (title: String, detail: String)? {
        if newAccounts.isEmpty { return nil }
        let isOne = newAccounts.count == 1
        let accounts = isOne ? "bank account" : "bank accounts"
        return (
            "\(newAccounts.count.formatted()) \(accounts) not in Purser yet",
            isOne
                ? "Your bank feed delivers this account, and no Purser account receives it. "
                    + "Map it to import its transactions, or ignore it if it is a duplicate or "
                    + "does not belong here."
                : "Your bank feed delivers these accounts, and no Purser account receives them. "
                    + "Map each to import its transactions, or ignore one if it is a duplicate "
                    + "or does not belong here."
        )
    }
}
