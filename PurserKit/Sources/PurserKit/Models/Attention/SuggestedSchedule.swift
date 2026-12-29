import Foundation
import PurserAPI

/// A recommended scheduled transaction being edited before it is created: the fields the web edits
/// (`ScheduleCard` in `SuggestionCard.tsx`), and only what changed goes to the server.
public struct SuggestedSchedule: Sendable {
    public var form: ScheduleForm
    /// What the recommendation calls it.
    public let name: String
    private let opened: ScheduleForm
    private let draft: JSONValue

    /// Nil for a draft without a day or a rule, which no server sends.
    init?(draft: JSONValue, name: String, accounts: [ScheduleForm.Account], today: LedgerDay) {
        guard let start = draft.day("dtstart"), let rule = draft.text("rrule") else { return nil }
        var form = ScheduleForm(accounts: accounts, account: draft.text("account"), today: today)
        form.target =
            draft.text("counterparty_account").map { "[\($0)]" } ?? draft.text("category")
        form.payee = draft.text("payee") ?? ""
        form.memo = draft.text("memo") ?? ""
        form.amountType = draft.text("amount_type") ?? "fixed"
        form.amount = draft.money("amount")
        form.picker = CadencePicker(RepeatRule(rule), today: today)
        form.start = start
        self.form = form
        self.name = name
        self.draft = draft
        opened = form
    }

    /// The first thing that is missing. Nil when it can be created.
    public var missing: String? {
        if !form.isTransfer, form.matchedWords == nil {
            return "Enter a payee (or a memo) to save."
        }
        return form.picker.rule.isEmpty ? "Enter the repeat rule to save." : nil
    }

    /// The draft's fields the person changed, as the server takes them. Empty when none did.
    var edits: [String: JSONValue] {
        var edits: [String: JSONValue] = [:]
        if form.payee != opened.payee { edits["payee"] = .text(form.payee) }
        if form.memo != opened.memo { edits["memo"] = .text(form.memo) }
        // The draft's name is its label. Left alone, it would be read as a memo.
        if !edits.isEmpty {
            let label = [form.memo, form.payee, draft.text("name") ?? ""]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
            if let label { edits["name"] = .string(label) }
        }
        if form.picker.rule != opened.picker.rule, rule.text != draft.text("rrule") {
            edits["rrule"] = .string(rule.text)
        }
        if form.start != opened.start { edits["dtstart"] = .day(form.start) }
        if form.amount != opened.amount { edits["amount"] = .money(form.amount) }
        if form.target != opened.target {
            let category = form.isTransfer ? nil : form.target
            if category != draft.text("category") { edits["category"] = .text(category ?? "") }
            if form.otherAccount != draft.text("counterparty_account") {
                edits["counterparty_account"] = .text(form.otherAccount ?? "")
            }
        }
        return edits
    }

    /// A picked rule keeps the end and the dates the picker does not edit.
    private var rule: RepeatRule {
        guard form.picker.cadence != .custom else { return form.picker.rule }
        return form.picker.rule.keepingExtras(of: RepeatRule(draft.text("rrule") ?? ""))
    }
}

extension AttentionModel {
    /// A recommended schedule to edit, and the categories to choose from. Nil for any other item.
    public func suggestedSchedule(_ id: String, today: LedgerDay) async throws -> (
        schedule: SuggestedSchedule, categories: [ScheduleForm.Account]
    )? {
        guard let card = card(id), card.kind == "schedule" else { return nil }
        let categories = try await client.get(
            .get("/categories"), as: [ScheduleForm.Account].self)
        return SuggestedSchedule(
            draft: card.draft, name: card.draft.text("name") ?? card.headline, accounts: accounts,
            today: today
        ).map { ($0, categories) }
    }

    /// Create with Edits. Without an edit it is accepted as it was shown.
    public func create(_ schedule: SuggestedSchedule, from id: String) async throws {
        try await accept(id, edits: schedule.edits)
    }
}
