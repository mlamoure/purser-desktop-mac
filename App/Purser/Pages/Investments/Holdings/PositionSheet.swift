import PurserKit
import SwiftUI

/// The form for a new position, a count of its shares, a purchase or a split.
struct PositionSheet: View {
    @Bindable var form: PositionForm
    let save: () async throws -> Void

    var body: some View {
        FormSheet(
            title: form.title, action: form.button, isReady: isReady,
            returnKey: .savesOnceRead, save: send
        ) {
            switch form.action {
            case .add: added
            case .setQuantity: counted
            case .buy: bought
            case .split: split
            }
        }
        .helpTopic(.investments)
    }

    private func isReady(_ state: FormState) -> Bool { form.isReady }

    /// What the form refuses is said beside its field.
    private func send() async throws {
        do {
            try await save()
        } catch let problem as PositionForm.Problem {
            throw FieldProblem(problem.field, problem.message)
        }
    }

    // MARK: Fields

    private func text(
        _ label: String, _ field: String, _ text: Binding<String>, width: CGFloat = 130,
        prompt: String? = nil, note: String? = nil
    ) -> some View {
        FormRow(label, field: field) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                PositionField(label: label, field: field, text: text, width: width, prompt: prompt)
                ReadingText(form.reading(field))
            }
            if let note { FieldNote(note) }
        }
    }

    private func day(_ label: String) -> some View {
        FormRow(label, field: "day") {
            DateFieldView(value: $form.day, today: form.today, latest: form.today).fixedSize()
        }
    }

    @ViewBuilder private var added: some View {
        text("Symbol", "symbol", $form.symbol)
        FormRow("Type", field: "kind") {
            Picker("Type", selection: Binding(get: { form.kind }, set: { form.chosenKind = $0 })) {
                Text("Stock or fund").tag("security")
                Text("Crypto").tag("crypto")
            }
            .labelsHidden()
            .fixedSize()
            if let note = form.kindNote { FieldNote(note) }
        }
        text("Quantity", "quantity", $form.quantity)
        day("As of")
        text("Cost basis (total)", "costBasis", $form.costBasis, prompt: "optional")
    }

    @ViewBuilder private var counted: some View {
        text("Quantity", "quantity", $form.quantity)
        day("As of")
        text(
            "Cost basis (total)", "costBasis", $form.costBasis, prompt: form.basisNow,
            note:
                "The total cost basis of the shares after this count. Left empty, a re-count of "
                + "the same number of shares keeps the basis, a new count makes it unknown, and "
                + "0 shares have none.")
    }

    @ViewBuilder private var bought: some View {
        text("Shares", "quantity", $form.quantity)
        text("Price per share", "price", $form.price)
        text("Fees", "fees", $form.fees, prompt: "optional")
        day("Trade date")
        if !form.candidates.isEmpty {
            FormRow("This purchase is lot", field: "lot") {
                Picker("This purchase is lot", selection: lot) {
                    if form.lot == nil { Text("Choose…").tag(String?.none) }
                    ForEach(form.candidates) { Text($0.label).tag(String?.some($0.id)) }
                    Divider()
                    Text("A new lot").tag(String?.some(""))
                }
                .labelsHidden()
                .frame(maxWidth: 320, alignment: .leading)
                FieldNote(
                    "A purchase whose lot your broker's lot list already holds is that lot: "
                        + "linking it keeps one lot, and the capture's count already includes the "
                        + "shares. As a new lot, the buy is refused when a later count already "
                        + "holds them, and otherwise adds them again.")
            }
        }
        FormRow("Cash", field: "cash") {
            Toggle("Paid with cash in this account", isOn: $form.isPaidWithCash)
            FieldNote(
                "Leave this off for shares that came in without this account's cash, such as a "
                    + "payroll plan purchase. They count as money you added.")
        }
    }

    private var lot: Binding<String?> {
        Binding(get: { form.lot }, set: { form.chosenLot = $0 })
    }

    @ViewBuilder private var split: some View {
        text("New shares", "newShares", $form.newShares, width: 60)
        text(
            "For old shares", "oldShares", $form.oldShares, width: 60,
            note: "2 new for 1 old is a 2-for-1 split; 1 new for 10 old is a reverse split.")
        FormRow("Effective date", field: "day") {
            DateFieldView(value: $form.day, today: form.today, latest: form.today).fixedSize()
            FieldNote(
                "The first day the shares trade split. Each lot keeps its total cost basis and "
                    + "holding period.")
        }
        text(
            "Cash in lieu", "cashInLieu", $form.cashInLieu, prompt: "optional",
            note: "The cash the broker paid for the fractional share the split left, if any.")
        if form.position?.tracksLots == true,
            !form.cashInLieu.trimmingCharacters(in: .whitespaces).isEmpty
        {
            FormRow("Fractional share from", field: "lotMethod") {
                Picker("Lots the fractional share comes from", selection: $form.lotMethod) {
                    Text("First in, first out").tag("fifo")
                    Text("Last in, first out").tag("lifo")
                    Text("Highest basis first").tag("hifo")
                }
                .labelsHidden()
                .fixedSize()
            }
        }
    }
}

/// A number of shares or a price: it can have ten decimal places, so it is kept as it is typed and
/// read when the form is sent.
private struct PositionField: View {
    let label: String
    let field: String
    @Binding var text: String
    let width: CGFloat
    let prompt: String?
    @Environment(\.formState) private var state

    var body: some View {
        TextField(label, text: $text, prompt: prompt.map { Text($0) })
            .monospacedDigit()
            .formText(width: width)
            // What was said about it is over once it changes.
            .onChange(of: text) { state?.changed(field, problem: nil) }
            .accessibilityIdentifier("position.\(field)")
    }
}

/// What a field means, under it.
struct FieldNote: View {
    let words: String

    init(_ words: String) { self.words = words }

    var body: some View {
        Text(words)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 320, alignment: .leading)
    }
}

/// The changes of a position, from the holdings and from a holding's own page.
@MainActor enum PositionActions {
    /// The commands that open a form.
    static func action(_ command: CommandID) -> PositionForm.Action? {
        switch command {
        case .addPosition: .add
        case .setQuantity: .setQuantity
        case .recordBuy: .buy
        case .recordSplit: .split
        default: nil
        }
    }

    static func allows(_ command: CommandID, on position: EditablePosition?) -> Bool {
        guard let position else { return false }
        if command == .closePosition { return position.canClose }
        return action(command).map(position.allows) ?? false
    }

    static func show(
        _ action: PositionForm.Action, account: String, position: EditablePosition? = nil,
        session: AppSession, in window: NSWindow, saved: @escaping () -> Void = {}
    ) {
        guard
            let form = PositionForm(action, account: account, position: position, session: session)
        else { return }
        var notice: String?
        PositionSheet(form: form) {
            try await UndoableWrite.irreversibly(in: window) { notice = try await form.save() }
            saved()
        }
        .environment(\.values, session.values)
        .present(in: window) {
            // What has to be done after it, which the person must have read.
            guard let notice else { return }
            let alert = NSAlert()
            alert.messageText = "The buy was recorded."
            alert.informativeText = notice
            alert.beginSheetModal(for: window.frontSheet)
        }
    }

    static func close(
        _ position: EditablePosition, in window: NSWindow, _ run: @escaping () async throws -> Void
    ) {
        change(
            "Close \(position.symbol)?",
            "This position holds nothing. Its history stays, and can only be read.",
            action: "Close Position", failed: "The position was not closed.", in: window, run)
    }

    static func void(in window: NSWindow, _ run: @escaping () async throws -> Void) {
        change(
            HoldingPageModel.voidQuestion, HoldingPageModel.voidDetail, action: "Void",
            failed: "The closed lot was not voided.", in: window, run)
    }

    private static func change(
        _ question: String, _ detail: String, action: String, failed: String,
        in window: NSWindow, _ run: @escaping () async throws -> Void
    ) {
        Task {
            guard
                await Alerts.confirm(
                    question, detail: detail, action: action, undoable: false, in: window)
            else { return }
            do {
                try await UndoableWrite.irreversibly(in: window, run)
            } catch is CancellationError {
            } catch { Alerts.show(error, title: failed, in: window) }
        }
    }
}
