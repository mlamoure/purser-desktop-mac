import AppKit
import PurserKit
import SwiftUI

extension AttentionDecisions {
    func showSheet(_ action: AttentionAction, on id: String, in window: NSWindow) {
        let irreversibly:
            @MainActor (@escaping @MainActor () async throws -> Void) async throws -> Void = {
                try await UndoableWrite.irreversibly(in: window, $0)
            }
        let values = session.values
        let model = model
        switch action {
        case .find:
            guard let find = model.findModel(id) else { return }
            FindSheet(model: find) { posted in
                try await irreversibly { try await model.link(id, to: posted) }
            }
            .environment(\.tableDefaults, session.preferences).environment(\.values, values)
            .present(in: window)
        case .pick:
            guard let pick = model.pickModel(id) else { return }
            PickSheet(model: pick) { posted in
                try await irreversibly { try await model.pick(posted, for: id) }
            }
            .environment(\.tableDefaults, session.preferences).environment(\.values, values)
            .present(in: window)
        case .link:
            guard let link = model.linkModel(id), let item = model.item(id) else { return }
            LinkSheet(model: link, item: item) { options in
                try await irreversibly { try await model.link(id, options: options) }
            }
            .environment(\.values, values).present(in: window)
        case .settle:
            guard let payment = model.payment(id), let today = session.today else { return }
            PaymentSheet(payment: payment, today: today) { amount, day in
                try await irreversibly { try await model.settle(id, amount: amount, on: day) }
            }
            .environment(\.values, values).present(in: window)
        case .chooseDate:
            guard let today = session.today, let note = model.dateNote(id) else { return }
            DateSheet(note: note, day: model.expectedDay(id) ?? today, today: today) { day in
                try await irreversibly { try await model.reschedule(id, to: day) }
            }
            .environment(\.values, values).present(in: window)
        default: break
        }
    }
}

/// A sheet that holds more than fields says how wide it is: a form alone takes the least it can.
private enum SheetWidth {
    static let table: CGFloat = 800
    static let text: CGFloat = 600
}

/// The bank transactions to choose from. Return on one is the sheet's own button.
private struct CandidateTable: NSViewControllerRepresentable {
    let rows: [AttentionCandidate]
    @Binding var selection: String?
    @Environment(\.tableDefaults) private var defaults

    @MainActor final class Coordinator {
        var selection: Binding<String?>?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSViewController(context: Context) -> TableController<AttentionCandidate> {
        typealias Column = TableColumn<AttentionCandidate>
        var account = Column("account", "Account") { CellContent($0.account) }
        account.width = 140
        var difference = Column("difference", "Difference") { CellContent($0.difference) }
        difference.width = 250
        var text = Column("text", "Description") { CellContent($0.text, help: $0.text) }
        text.width = 150
        let table = TableController<AttentionCandidate>(
            name: "attention.candidates",
            columns: [
                Column("date", "Date", kind: .date) { CellContent($0.date) },
                text, account, Column("amount", "Amount", kind: .amount) { CellContent($0.amount) },
                difference,
            ], defaults: defaults)
        table.table.setAccessibilityLabel("Transactions")
        table.table.allowsMultipleSelection = false
        table.rowWords = (one: "transaction", many: "transactions")
        table.typeSelect = { $0.text }
        table.spoken = { "\($0.date), \($0.text), \($0.account), \($0.amount), \($0.difference)" }
        table.onSelect = { [coordinator = context.coordinator] in
            coordinator.selection?.wrappedValue = $0.first?.id
        }
        table.onOpen = { [weak table] _ in
            // The sheet's default button is SwiftUI's, which answers to the key alone.
            guard let window = table?.view.window,
                let key = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: "\r",
                    charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)
            else { return }
            _ = window.performKeyEquivalent(with: key)
        }
        // The arrows choose at once.
        let start = KeyboardStart()
        start.table = table.table
        table.view.addSubview(start)
        return table
    }

    func updateNSViewController(
        _ table: TableController<AttentionCandidate>, context: Context
    ) {
        context.coordinator.selection = $selection
        if table.given != rows { table.setRows(rows) }
        if let selection, table.selection.first?.id != selection {
            table.select(selection, scroll: true)
        }
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize, nsViewController: TableController<AttentionCandidate>,
        context: Context
    ) -> CGSize? { CGSize(width: proposal.width ?? SheetWidth.table - 40, height: 220) }
}

/// Gives the table the keyboard when it comes into the sheet, which is after its rows are read.
private final class KeyboardStart: NSView {
    weak var table: NSTableView?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Once the sheet has placed it.
        Task { [weak self] in
            guard let self, let table else { return }
            window?.makeFirstResponder(table)
        }
    }
}

/// Find Payment, Deposit, Transfer or Transaction.
struct FindSheet: View {
    @Bindable var model: FindPaymentModel
    let link: (String) async throws -> Void

    var body: some View {
        FormSheet(
            title: model.title, action: model.action,
            isReady: { _ in model.selection != nil && !model.isReading },
            save: { if let chosen = model.selection { try await link(chosen) } }
        ) {
            VStack(alignment: .leading, spacing: 12) {
                CandidateArea(
                    rows: model.candidates, isReading: model.isReading, problem: model.problem,
                    selection: $model.selection
                ) { await model.read() }
                HStack(alignment: .firstTextBaseline) {
                    Text(model.summary)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if model.canSearchMore {
                        Button("Search More Dates") { Task { await model.searchMore() } }
                            .disabled(model.isReading)
                    }
                }
                .font(.subheadline)
                if let comparison = model.comparison { AttentionComparison(comparison: comparison) }
                if let note = model.note {
                    Text(note).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .helpTopic(.matches)
        .frame(width: SheetWidth.table)
        .task { await model.read() }
    }
}

/// Pick the Right One, after Not This One.
private struct PickSheet: View {
    @Bindable var model: PickMatchModel
    let match: (String) async throws -> Void

    var body: some View {
        FormSheet(
            title: "Pick the Right One", action: "Match",
            isReady: { _ in model.selection != nil && !model.isReading },
            save: { if let chosen = model.selection { try await match(chosen) } }
        ) {
            CandidateArea(
                rows: model.candidates, isReading: model.isReading, problem: model.problem,
                selection: $model.selection
            ) { await model.read() }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .helpTopic(.matches)
        .frame(width: SheetWidth.table)
        .task { await model.read() }
    }
}

private struct CandidateArea: View {
    let rows: [AttentionCandidate]
    let isReading: Bool
    let problem: String?
    @Binding var selection: String?
    let read: () async -> Void

    var body: some View {
        if let problem {
            HStack {
                ProblemText(problem)
                Button("Try Again") { Task { await read() } }
            }
        } else if rows.isEmpty {
            Text(isReading ? "Loading bank transactions…" : "No bank transactions here.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 60)
        } else {
            CandidateTable(rows: rows, selection: $selection)
        }
    }
}

/// Links a possible transfer, or matches a bank row to its split entry, with or without a rule for
/// the next ones.
private struct LinkSheet: View {
    @Bindable var model: LinkModel
    let item: AttentionItem
    let link: (LinkOptions) async throws -> Void

    private var isTransfer: Bool { item.buttons.contains { $0.title == "Link as Transfer…" } }

    var body: some View {
        FormSheet(
            title: isTransfer ? "Link as Transfer" : "Match to the Split Entry",
            action: isTransfer ? "Link" : "Match", isReady: { _ in !model.isChecking },
            save: { try await link(model.options) }
        ) {
            VStack(alignment: .leading, spacing: 14) {
                if let comparison = item.comparison { AttentionComparison(comparison: comparison) }
                if model.isChecking {
                    Text("Checking for a rule…").foregroundStyle(.secondary)
                } else if let problem = model.problem {
                    ProblemText(problem)
                } else if let covered = model.covered {
                    sentence(covered)
                } else if model.offersRule {
                    Toggle("Link these automatically from now on", isOn: $model.makesRule)
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(model.ruleLines, id: \.self) { sentence($0) }
                    }
                    .padding(.leading, 20)
                    if let title = model.earlierTitle {
                        Toggle(title, isOn: $model.linksEarlier).padding(.leading, 20)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .helpTopic(.matches)
        .frame(width: SheetWidth.text)
        .task { await model.read() }
    }

    private func sentence(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Mark Paid, Mark Received or Record Transfer.
struct PaymentSheet: View {
    let payment: AttentionModel.Payment
    let today: LedgerDay
    let record: (Money, LedgerDay) async throws -> Void

    /// Starts as what was scheduled. Emptied, it is no amount: never the scheduled one again.
    @State private var amount: Money?
    @State private var day: LedgerDay

    init(
        payment: AttentionModel.Payment, today: LedgerDay,
        record: @escaping (Money, LedgerDay) async throws -> Void
    ) {
        self.payment = payment
        self.today = today
        self.record = record
        _amount = State(initialValue: payment.amount)
        _day = State(initialValue: payment.date ?? today)
    }

    var body: some View {
        FormSheet(title: payment.title, action: payment.action, save: save) {
            FormRow(payment.amountLabel, field: "amount") {
                AmountFieldView(value: $amount, currency: payment.currency)
            }
            FormRow("Date:", field: "date") { DateFieldView(value: $day, today: today) }
            Text(payment.note)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 340, alignment: .leading)
        }
        .helpTopic(.bills)
    }

    private func save() async throws {
        guard let amount, !amount.isZero else {
            throw FieldProblem("amount", "Type the amount.")
        }
        try await record(amount, day)
    }
}

/// Change Expected Date › Choose Date….
private struct DateSheet: View {
    let note: String
    @State var day: LedgerDay
    let today: LedgerDay
    let move: (LedgerDay) async throws -> Void

    var body: some View {
        FormSheet(
            title: "Change Expected Date", action: "Change Date", save: save
        ) {
            FormRow("Expected:", field: "date") { DateFieldView(value: $day, today: today) }
            Text(note)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 340, alignment: .leading)
        }
        .helpTopic(.bills)
    }

    private func save() async throws { try await move(day) }
}
