import PurserKit
import SwiftUI

// The sheets a change of a row asks something in.

/// Quiet words of a sheet, as wide as its fields.
private struct SheetWords: View {
    private let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 400, alignment: .leading)
    }
}

/// What an edit of a posted row changes, before it is made.
struct ReviewSheet: View {
    let review: PostedReview
    let apply: () async throws -> Void

    var body: some View {
        FormSheet(
            title: "Review Edit", action: review.action,
            returnKey: review.removals.isEmpty ? .savesOnceRead : .none, save: apply
        ) {
            VStack(alignment: .leading, spacing: 14) {
                if !review.removals.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        SheetWords(PostedReview.warning)
                        ForEach(review.removals) { removal in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(removal.title).fontWeight(.medium)
                                ForEach(removal.entries, id: \.self) { entry($0) }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(PostedReview.heading).fontWeight(.semibold)
                        .accessibilityAddTraits(.isHeader)
                    if review.changes.isEmpty { SheetWords(PostedReview.noChanges) }
                    ForEach(review.changes, id: \.self) { change in
                        LabeledContent(change.account) {
                            Text(change.amount).monospacedDigit().textSelection(.enabled)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(change.account), \(change.spoken)")
                    }
                }
            }
            .frame(width: 420, alignment: .leading)
        }
        .helpTopic(.register)
        .accessibilityIdentifier("account.review")
    }

    private func entry(_ entry: PostedReview.Removal.Entry) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(entry.title)
            ForEach(entry.postings, id: \.self) {
                Text($0).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

/// Voids a row, with a note.
struct VoidSheet: View {
    let question: String
    let void: (String) async throws -> Void
    @State private var note = ""

    static let longestNote = 500

    var body: some View {
        FormSheet(
            title: "Void Transaction", action: "Void", returnKey: .savesOnceRead,
            save: { try await void(note) }
        ) {
            SheetWords(question)
            FormRow("Note (optional)", field: "note") {
                TextField("", text: $note.limited(to: Self.longestNote))
                    .accessibilityLabel("Note (optional)")
                    .formText(width: 260)
            }
        }
        .helpTopic(.register)
        .accessibilityIdentifier("account.void")
    }
}

/// Accepts what a reconcile posted as it is.
struct AcceptAdjustmentSheet: View {
    let question: String
    let accept: (String) async throws -> Void
    @State private var note = ""

    static let longestNote = 200

    var body: some View {
        FormSheet(
            title: "Accept Adjustment", action: "Accept Adjustment", returnKey: .savesOnceRead,
            save: { try await accept(note) }
        ) {
            SheetWords(question)
            FormRow("Why it is right (optional)", field: "note") {
                TextField("", text: $note.limited(to: Self.longestNote))
                    .accessibilityLabel("Why it is right (optional)")
                    .formText(width: 260)
            }
        }
        .accessibilityIdentifier("account.accept")
    }
}

/// Another amount or date for one occurrence.
struct OverrideSheet: View {
    @State var amount: Money?
    @State var date: LedgerDay
    let today: LedgerDay
    let currency: String
    let save: (Money?, LedgerDay) async throws -> Void

    var body: some View {
        FormSheet(title: "Override This Occurrence", action: "Save", save: submit) {
            FormRow("Amount", field: "amount") {
                AmountFieldView(value: $amount, currency: currency)
            }
            FormRow("Date", field: "date") { DateFieldView(value: $date, today: today) }
        }
        .helpTopic(.bills)
        .accessibilityIdentifier("account.override")
    }

    private func submit() async throws {
        guard let amount else { throw FieldProblem("amount", "Enter an amount.") }
        do { try await save(amount, date) } catch let problem as RowProblem {
            throw FieldProblem(problem.field.rawValue, problem.sentence)
        }
    }
}

/// Links the two rows of a recommended transfer.
struct LinkTransferSheet: View {
    @Bindable var link: LinkModel
    let subtitle: String?
    /// The second runs when the rule is to be adjusted in Settings afterwards.
    let save: (LinkOptions, _ adjusts: Bool) async throws -> Void

    var body: some View {
        FormSheet(
            title: "Link Transfer", action: "Link Transfer", isReady: { _ in !link.isChecking },
            returnKey: .savesOnceRead, save: { try await save(link.options, false) }
        ) {
            VStack(alignment: .leading, spacing: 12) {
                if let subtitle { SheetWords(subtitle) }
                LinkOptionsView(link: link) { try await save(link.options, true) }
            }
            .frame(width: 480, alignment: .leading)
        }
        .helpTopic(.matches)
        .task { await link.read() }
        .accessibilityIdentifier("account.link")
    }
}

/// Whether the next ones are linked by themselves, and the earlier ones too.
struct LinkOptionsView: View {
    @Bindable var link: LinkModel
    /// Links, and opens the rule that was made.
    let adjust: () async throws -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if link.isChecking {
                Text("Checking for a rule…").foregroundStyle(.secondary)
            } else if let problem = link.problem {
                ProblemText(problem)
            } else if let covered = link.covered {
                quiet(covered)
            } else if link.offersRule {
                Toggle("Link these automatically from now on", isOn: $link.makesRule)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(link.ruleLines, id: \.self) { quiet($0) }
                }
                .padding(.leading, 20)
                if let title = link.earlierTitle {
                    Toggle(title, isOn: $link.linksEarlier).padding(.leading, 20)
                }
                if link.makesRule {
                    SheetAction("Adjust…", action: adjust)
                        .help("Links these, then opens the rule in Settings")
                        .padding(.leading, 20)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func quiet(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Another way to finish a form sheet than its default button. The sheet closes when it is done.
struct SheetAction: View {
    let title: String
    var closes = true
    let action: () async throws -> Void
    @Environment(\.formSubmit) private var submit

    init(_ title: String, closes: Bool = true, action: @escaping () async throws -> Void) {
        self.title = title
        self.closes = closes
        self.action = action
    }

    var body: some View {
        Button(title) { submit?(closes: closes, action) }
    }
}

/// One of several rows: the bank transaction that paid a planned one, a transfer's other side.
struct RowPickerSheet: View {
    enum Answer {
        case chosen
        /// Links, and opens the rule that was made.
        case adjust
        case none
        /// The chosen pair is no transfer.
        case reject
    }

    @Bindable var picker: RowPicker
    let answer: (Answer) async throws -> Void
    @FocusState private var hasKeyboard: Bool

    var body: some View {
        FormSheet(
            title: picker.title, action: picker.action,
            isReady: { _ in picker.selection != nil && picker.link?.isChecking != true },
            returnKey: .savesOnceRead, save: { try await answer(.chosen) }
        ) {
            VStack(alignment: .leading, spacing: 12) {
                if let question = picker.question { SheetWords(question) }
                rows
                if let link = picker.link {
                    LinkOptionsView(link: link) { try await answer(.adjust) }
                }
                if picker.canReject, picker.selection != nil {
                    SheetAction(Recommendation.notATransfer, closes: false) {
                        try await answer(.reject)
                    }
                    .help(Recommendation.notATransferHelp)
                }
                if let none = picker.noneAction {
                    SheetAction(none) { try await answer(.none) }
                }
            }
            .frame(width: 560, alignment: .leading)
        }
        .helpTopic(.matches)
        .task { await picker.read() }
        .accessibilityIdentifier("account.pick")
    }

    @ViewBuilder private var rows: some View {
        if let problem = picker.problem {
            HStack {
                ProblemText(problem)
                Button("Try Again") { Task { await picker.read() } }
            }
        } else if picker.rows.isEmpty {
            Text(picker.isReading ? picker.reading : picker.none).foregroundStyle(.secondary)
        } else {
            List(picker.rows, selection: $picker.selection) { row in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(row.date).foregroundStyle(.secondary).frame(width: 90, alignment: .leading)
                    Text(row.name).lineLimit(1).help(row.name)
                    Spacer()
                    Text(row.note).foregroundStyle(.secondary).lineLimit(1)
                    Text(row.amount).monospacedDigit().frame(minWidth: 80, alignment: .trailing)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(row.spoken)
            }
            .listStyle(.bordered)
            .frame(height: min(220, CGFloat(picker.rows.count) * 28 + 24))
            .accessibilityLabel("Transactions")
            .focused($hasKeyboard)
            .onAppear { hasKeyboard = true }
        }
    }
}

/// What to do with a new row that may be saved already.
enum DoubtAnswer {
    case show, saveAgain, keepEditing

    /// Return never saves it again.
    @MainActor static func ask(_ doubt: SaveDoubt, in window: NSWindow) async -> DoubtAnswer {
        guard doubt.found != nil else {
            return await Alerts.confirm(
                SaveDoubt.question, detail: doubt.detail, action: "Save Again",
                keep: "Keep Editing", undoable: false, in: window) ? .saveAgain : .keepEditing
        }
        return switch await alert(for: doubt).beginSheetModal(for: window.frontSheet) {
        case .alertSecondButtonReturn: .show
        case .alertThirdButtonReturn: .saveAgain
        default: .keepEditing
        }
    }

    /// Return and Escape keep the fields: the row that was found may be an older one just like it.
    @MainActor static func alert(for doubt: SaveDoubt) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = SaveDoubt.question
        alert.informativeText = doubt.detail
        let keep = alert.addButton(withTitle: "Keep Editing")
        alert.addButton(withTitle: "Show in New Window")
        alert.addButton(withTitle: "Save Again").hasDestructiveAction = true
        // A button has one key.
        alert.accessoryView = EscapeKey { [weak keep] in keep?.performClick(nil) }
        return alert
    }
}
