import Foundation

/// What the page draws: the server's types as groups, and under each its items. An item is one
/// line; the open one also shows its comparison and its buttons.
public struct AttentionSection: Identifiable, Equatable, Sendable {
    /// The type's key.
    public let id: String
    public let title: String
    public let help: String
    public let count: Int
    public let level: AttentionLevel
    /// Something may be wrong, which the heading marks.
    public let isProblem: Bool
    /// The uncategorized rows' two numbers.
    public internal(set) var detail: String?
    public internal(set) var items: [AttentionItem] = []
    /// In place of items: loading, a read that failed, or nothing here now.
    public internal(set) var message: Message?
    /// Something of it is not read yet.
    public internal(set) var isReading = false

    /// The type without its items, as its heading draws it.
    public var heading: AttentionSection {
        var heading = self
        heading.items = []
        return heading
    }
    /// How many matches Confirm N with Small Differences takes. Zero without the button.
    public internal(set) var bulkCount = 0
    public internal(set) var canDismissAll = false
    /// More items than the page has read.
    public internal(set) var more = 0
    public internal(set) var isBusy = false
    /// What an action on the whole group did, or why it did not.
    public internal(set) var status: String?
    public internal(set) var problem: String?

    public struct Message: Equatable, Sendable {
        public let text: String
        public let canTryAgain: Bool
    }
}

/// The toolbar's segments.
public enum AttentionLevel: String, CaseIterable, Sendable {
    case all, attention, recommendations, done

    /// From the server's level. One that a newer server adds is for the person to see.
    init(server: String) {
        self =
            switch server {
            case "recommended": .recommendations
            case "done": .done
            default: .attention
            }
    }
}

public enum AttentionSort: String, CaseIterable, Sendable {
    case oldest, confidence, difference

    public var title: String {
        switch self {
        case .oldest: "Oldest First"
        case .confidence: "Strongest First"
        case .difference: "Largest Difference First"
        }
    }
}

public struct AttentionItem: Identifiable, Equatable, Sendable {
    public let id: String
    /// Its group's id.
    public let type: String
    public internal(set) var title: String
    /// The rest of its one line.
    public internal(set) var facts = ""
    public internal(set) var amount: Amount?
    public internal(set) var badges: [Badge] = []
    public internal(set) var comparison: Comparison?
    public internal(set) var lines: [Line] = []
    public internal(set) var tables: [Table] = []
    public internal(set) var buttons: [Button] = []
    /// The ⋯ menu.
    public internal(set) var menu: [Button] = []
    /// Two rows that could each take the other's bank transaction.
    public internal(set) var pairing: Pairs?
    /// Holdings to price.
    public internal(set) var prices: [Price] = []
    /// What was decided. Nil while it waits for a decision.
    public internal(set) var status: String?
    public internal(set) var canUndo = false
    public internal(set) var followUp: FollowUp?
    /// Why the last action on it failed.
    public internal(set) var problem: String?
    public internal(set) var isBusy = false
    /// Where its row or its account is.
    public internal(set) var place: AttentionPlace?
    /// The server's ids a link can name it by.
    var links: [String] = []

    init(_ id: String, type: String, title: String) {
        self.id = id
        self.type = type
        self.title = title
    }

    /// Its default button, which Return runs. Nil once decided with nothing left to answer.
    public var defaultButton: Button? {
        (followUp?.buttons ?? buttons).first { $0.isDefault && $0.isEnabled }
    }

    /// Every button and menu item it has now.
    public var actions: [Button] {
        buttons.flatMap { $0.choices.isEmpty ? [$0] : $0.choices } + menu
            + (followUp?.buttons ?? [])
    }

    /// The item with only the buttons that `isOffered`. When the default one goes, the next takes
    /// its place, if it only leads somewhere.
    public func keeping(_ isOffered: (AttentionAction) -> Bool) -> AttentionItem {
        var item = self
        let hadDefault = buttons.contains(where: \.isDefault)
        item.buttons = buttons.filter {
            $0.action == .menu ? isOffered(.chooseDate) : isOffered($0.action)
        }
        item.menu = menu.filter { isOffered($0.action) }
        if hadDefault, !item.buttons.contains(where: \.isDefault),
            let next = item.buttons.firstIndex(where: {
                if case .go = $0.action { true } else { false }
            })
        {
            item.buttons[next].isDefault = true
        }
        item.canUndo = canUndo && isOffered(.undo)
        item.followUp = isOffered(.noThanks) ? followUp : nil
        return item
    }

    /// What VoiceOver reads for its one line.
    public var spoken: String {
        var parts = [title, facts, amount?.spoken ?? ""]
        parts += badges.map(\.text)
        if let status { parts.append(status) }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    public struct Amount: Equatable, Sendable {
        public let text: String
        public let spoken: String
        public let isNegative: Bool
    }

    public enum Tone: Sendable { case plain, quiet, warning, good }

    public struct Badge: Equatable, Sendable {
        public let text: String
        public let tone: Tone
        /// What the words mean, where they could be taken for something else.
        public var help: String?
    }

    public struct Line: Equatable, Sendable {
        public let text: String
        public let tone: Tone

        public init(text: String, tone: Tone) {
            self.text = text
            self.tone = tone
        }

        static func plain(_ text: String) -> Line { Line(text: text, tone: .plain) }
        static func quiet(_ text: String) -> Line { Line(text: text, tone: .quiet) }
        static func warning(_ text: String) -> Line { Line(text: text, tone: .warning) }
    }

    /// Two rows to compare, one under the other, and how far apart they are.
    public struct Comparison: Equatable, Sendable {
        public struct Side: Equatable, Sendable {
            /// `Scheduled`, `Bank`, `Leaves`
            public let name: String
            public let date: String
            public let text: String
            public let amount: String
            let spokenAmount: String
            public var isNegative = false

            /// `Scheduled: Dec 26, PowerCo, minus 180 dollars`
            public var spoken: String {
                let parts = [date, text, spokenAmount].filter { !$0.isEmpty }
                return "\(name): \(parts.joined(separator: ", "))"
            }
        }

        public let sides: [Side]
        public let difference: String
        /// A difference of a quarter of the amount or more.
        public let isLarge: Bool

        /// Both sides and the difference, as VoiceOver reads them.
        public var spoken: String {
            (sides.map(\.spoken) + [difference]).filter { !$0.isEmpty }.joined(separator: ". ")
        }
    }

    public struct Table: Equatable, Sendable {
        public var title: String?
        public let headers: [String]
        public let rows: [[String]]
        /// The columns that hold amounts, which align at their end.
        public let amounts: Set<Int>
        /// The transaction each row is of, which its first column opens. Empty without any.
        public var places: [AttentionPlace?] = []
    }

    /// Which bank transaction is which entry's.
    public struct Pairs: Equatable, Sendable {
        public struct Entry: Equatable, Sendable, Identifiable {
            public let id: Int
            /// `Bank transaction for Northwind`
            public let label: String
            /// Its scheduled row.
            public let row: String
            /// The bank rows to choose from, in the same order for both.
            public let choices: [String]
            public let chosen: Int?
            /// How far the chosen one is from what was scheduled.
            public let difference: String?
            public let isLarge: Bool
        }
        public let entries: [Entry]
    }

    public struct Price: Equatable, Sendable, Identifiable {
        public var id: String { symbol }
        public let symbol: String
        /// `$1,200.00 at the price of Nov 1, 2026`
        public let facts: String
        /// What was saved for it here.
        public let status: String?
    }

    /// A question that a decision leaves.
    public struct FollowUp: Equatable, Sendable, Identifiable {
        public let id: String
        public let question: String
        /// The text to add, which the person may change first. Nil for a question of buttons only.
        public let text: String?
        public let buttons: [Button]
    }

    public struct Button: Equatable, Sendable, Identifiable {
        public let action: AttentionAction
        public let title: String
        public var isDefault = false
        public var isDestructive = false
        public var isEnabled = true
        public var help: String?
        /// The button opens a menu of these.
        public var choices: [Button] = []

        public var id: String { title }
    }
}

/// What a button does. The page opens a sheet, a question or another page for some
/// (`AttentionAction.needsPage`); the model does the others itself.
public enum AttentionAction: Hashable, Sendable {
    public enum Reject: String, Sendable { case exact, counterparty }

    // Late bills and unmatched entries.
    case find, settle, chooseDate, skip, remind, editSchedule, editEntry
    case move(to: LedgerDay)
    // Suggestions.
    case accept
    case reject(Reject)
    case snooze, link, pick, editFirst, evidence
    // Competing matches.
    case choose(entry: Int, bank: Int)
    case confirmBoth, reviewIndividually, compareAgain
    // After a decision.
    case undo, updateSchedule, confirmWithin, confirmAnyAmount, addBankText, noThanks
    case activateRule, leaveDraft
    // Done for you, other uncategorized, merging.
    case sendToReview, detach, snoozeOther, hideOther, review
    case go(AttentionPlace)
    /// A button that only opens its menu.
    case menu

    /// Whether the page has to ask or show something first.
    public var needsPage: Bool {
        switch self {
        case .find, .settle, .chooseDate, .skip, .editSchedule, .editEntry, .link, .pick,
            .editFirst, .review, .go, .menu:
            true
        default: false
        }
    }
}

/// Somewhere else in the app that an item leads to.
public enum AttentionPlace: Hashable, Sendable {
    /// A transaction in its account's register.
    case row(account: String, transaction: String)
    /// An account's transactions that need review.
    case review(account: String)
    case account(String)
    /// An account's entries that wait for the bank.
    case notCleared(account: String)
    case holdings(account: String)
    /// The transactions a search finds, in one account or all.
    case search(String, account: String?)
    case feedSettings(account: String)
    case connections, rules
    /// A scheduled transaction on Bills & income.
    case schedule(String)
}
