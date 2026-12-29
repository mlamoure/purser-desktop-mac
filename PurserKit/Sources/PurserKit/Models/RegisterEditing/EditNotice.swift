import Foundation

/// What a saved change came to, for the line above the rows, with the one call that takes it back
/// where the server has one. A posted row is replaced by its corrected copy, so the way back is a
/// request of its own that a person asks for by name.
public struct EditNotice: Sendable {
    public struct Undo: Sendable {
        public let title: String
        /// The button for VoiceOver, where the title alone does not say what comes back.
        public let spoken: String?
        let send: @MainActor @Sendable () async throws -> Void

        @MainActor public func callAsFunction() async throws { try await send() }
    }

    public let words: String
    public let help: String?
    public let undo: Undo?

    init(_ words: String, help: String? = nil, undo: Undo? = nil) {
        self.words = words
        self.help = help
        self.undo = undo
    }

    static let correctedHelp =
        "A posted row is never edited: Purser recorded a reversal and this corrected copy."
}

/// What the AI model said of a row, and the change it made.
public struct ModelReply: Sendable {
    public let words: String
    public let change: EditNotice?
}

extension RegisterEditor {
    /// After the edit that was reviewed.
    func edited(_ result: EditResult) -> EditNotice {
        EditNotice(
            "Transaction edit saved.",
            undo: .init(title: "Undo Edit", spoken: nil) { [self] in
                try await send(result.transactionID, RegisterWrites.undoEdit(result.editID))
            })
    }

    /// After a posted row got another category. `now` is the row that has it.
    func recategorized(_ row: RegisterTransaction, now: String, account: String) -> EditNotice? {
        let previous = row.categoryValue
        guard row.status == "posted", !previous.isEmpty, let context = page?.context
        else { return nil }
        let name = context.names.category(previous, moneyIn: row.isMoneyIn)
        return EditNotice(
            "\(RegisterRowWords(row, in: context).name) · Changed from \(name)",
            help: EditNotice.correctedHelp,
            undo: .init(title: "Undo", spoken: "Undo: back to \(name)") { [self] in
                try await send(now, RegisterWrites.category(now, previous, account: account))
            })
    }
}

extension NewRow {
    /// What becomes of a saved row that waits for its bank's. Nil for one that is complete.
    /// `isHidden` is a row dated ahead on a page that lists it in another view.
    func saved(isHidden: Bool) -> String? {
        guard mode == .waits else { return nil }
        let words =
            fields.transferTarget != nil
            ? "Saved. It stays out of the balance until it matches the bank's transaction."
            : "Saved. It counts from its date and remains not cleared until it matches."
        return isAhead && isHidden
            ? words + " Dated ahead, it is listed under Upcoming until its date." : words
    }
}
