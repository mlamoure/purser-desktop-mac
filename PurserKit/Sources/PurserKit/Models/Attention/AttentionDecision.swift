import Foundation

extension AttentionModel {
    /// What became of an item here.
    struct Decided {
        /// How the server takes it back. Only what one call restores (DESIGN.md §6),
        /// but for where the server says a row came from.
        enum Undo: Equatable {
            case suggestion(String)
            /// Two matches confirmed together, by their ids.
            case pair([String])
            case otherUncategorized
        }

        /// As it was when it was decided.
        let item: AttentionItem
        /// Its suggestion, which leaves the server's list.
        var card: Suggestion?
        var status: String
        var undo: Undo?
        var questions: [Question] = []
        /// What the answers to them did.
        var notes: [String] = []
        /// The card to pick another transaction for, after Not This One.
        var canPick = false
        /// It was taken back. An answer from before that can still arrive without the item, so its
        /// place is kept for a while.
        var isReturning = false
    }

    func isDecided(_ id: String) -> Bool { decided[id].map { !$0.isReturning } ?? false }

    /// What a decision leaves to ask, one at a time.
    enum Question: Equatable {
        case price(schedule: String, label: String, from: String, to: String, account: String?)
        case amount(schedule: String, label: String, percent: String?)
        case bankText(schedule: String, label: String, text: String)
        case rule(id: String, projected: Int)
    }

    /// A decided item: one line with what was done.
    func shown(_ decision: Decided) -> AttentionItem {
        var item = decision.item
        item.problem = problems[item.id]
        item.isBusy = busy.contains(item.id) || decision.isReturning
        if decision.isReturning { return item }
        item.status = decision.status
        item.badges = []
        item.buttons = []
        item.menu = []
        item.pairing = nil
        item.prices = []
        item.tables = []
        item.lines = decision.notes.map { .quiet($0) }
        item.canUndo = decision.undo != nil
        if decision.canPick {
            item.buttons = [.init(action: .pick, title: "Pick the Right One…")]
        }
        item.followUp = decision.questions.first.map(followUp)
        return item
    }

    /// Return answers No Thanks: pressing it again and again must never change a schedule or
    /// start a rule.
    private func followUp(_ question: Question) -> AttentionItem.FollowUp {
        let no = AttentionItem.Button(action: .noThanks, title: "No Thanks", isDefault: true)
        switch question {
        case .price(_, let label, let from, let to, let account):
            let words = words(on: account)
            return .init(
                id: "price",
                question: "Change \(label) from \(words.money(from)) to "
                    + "\(words.money(to))?", text: nil,
                buttons: [.init(action: .updateSchedule, title: "Update the Schedule"), no])
        case .amount(_, let label, let percent):
            var buttons = [
                AttentionItem.Button(action: .confirmAnyAmount, title: "Any Amount"), no,
            ]
            if let percent {
                buttons.insert(
                    .init(action: .confirmWithin, title: "Within \(values.plainPercent(percent))"),
                    at: 0)
            }
            return .init(
                id: "amount", question: "Confirm \(label) automatically from now on?", text: nil,
                buttons: buttons)
        case .bankText(_, _, let text):
            return .init(
                id: "bank-text", question: "Also match this bank text next time", text: text,
                buttons: [.init(action: .addBankText, title: "Add"), no])
        case .rule(_, let projected):
            let rows = values.count(projected, "row", "rows")
            return .init(
                id: "rule",
                question: "Rule created as a draft. It matches \(rows) in your history today. "
                    + "Active, it marks new rows like these as a securities trade as they arrive.",
                text: nil,
                buttons: [
                    .init(action: .activateRule, title: "Activate"),
                    .init(action: .leaveDraft, title: "Leave as Draft", isDefault: true),
                ])
        }
    }
}
