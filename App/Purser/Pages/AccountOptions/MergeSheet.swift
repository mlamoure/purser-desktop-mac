import AppKit
import PurserKit
import SwiftUI

/// Match Split Entries: the two sides beside each other, and what the server would make of them.
struct MergeSheet: View {
    let model: MergeModel
    let window: NSWindow
    @State private var chosenEntries: Set<String> = []
    @State private var chosenRows: Set<String> = []
    @Environment(\.values) private var values
    @Environment(\.sheet) private var sheet

    var body: some View {
        Group {
            if model.isEmpty { empty } else { form }
        }
        .task { await model.read() }
        .onChange(of: model.previewWords) {
            if let words = model.previewWords {
                AccessibilityNotification.Announcement(words).post()
            }
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                .sheetName(title)
            Text(MergeModel.nothing).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Done") { sheet?.close() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 400)
        .accessibilityIdentifier("account.merge")
    }

    private var title: String { "\(MergeModel.title) on \(model.account.name)" }

    private var form: some View {
        FormSheet(
            title: title, action: "Match", isReady: { _ in model.canMerge },
            returnKey: .savesOnceRead, save: merge
        ) {
            VStack(alignment: .leading, spacing: 12) {
                Text(MergeModel.lead).fixedSize(horizontal: false, vertical: true)
                if let problem = model.problem {
                    HStack(alignment: .firstTextBaseline) {
                        ProblemText(problem)
                        Button("Try Again") { Task { await model.read() } }.controlSize(.small)
                    }
                } else if model.isReading, model.entries.isEmpty {
                    Text("Loading the split entries…").foregroundStyle(.secondary)
                }
                HStack(alignment: .top, spacing: 14) {
                    entries
                    rows
                }
                Text(model.totals).monospacedDigit().accessibilityIdentifier("merge.totals")
                if let link = model.link {
                    LinkOptionsView(link: link) {
                        try await merge()
                        SettingsRegistry.open("rules", nil)
                    }
                }
                outcome
            }
            .frame(width: 780, alignment: .leading)
        }
        .accessibilityIdentifier("account.merge")
    }

    @ViewBuilder private var outcome: some View {
        Group {
            if let refusal = model.refusalWords {
                ProblemText(refusal).announces(refusal)
            } else {
                Text(
                    model.previewWords ?? "Tick at least one split entry and one bank transaction."
                )
                .foregroundStyle(model.previewWords == nil ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)
        .accessibilityIdentifier("merge.preview")
    }

    // MARK: The two sides

    private var entries: some View {
        side(
            "Split entries waiting for a bank transaction", none: "None.",
            isEmpty: model.entries.isEmpty
        ) {
            Table(model.entries, selection: $chosenEntries) {
                SwiftUI.TableColumn("") { (entry: MergeModel.Entry) in
                    TickBox(
                        label: spoken("Split entry", entry.name, entry.date, entry.amount),
                        isOn: model.isTicked(entry: entry.id)
                    ) { model.tick(entries: [entry.id], $0) }
                }
                .width(20)
                SwiftUI.TableColumn("Date") { entry in Text(day(entry.date)) }.width(
                    min: 56, ideal: 60)
                SwiftUI.TableColumn("Entry") { entry in
                    TwoLines(first: entry.name, second: entry.note)
                }
                SwiftUI.TableColumn("Amount") { entry in amount(entry.amount) }
                    .width(72).alignment(.trailing)
            }
            .contextMenu(forSelectionType: String.self) { ids in
                if let id = ids.first, ids.count == 1 {
                    Button("Keep as Recorded") { keep(id) }
                }
            }
            .onSpace {
                toggle(chosenEntries, isTicked: model.isTicked(entry:)) {
                    model.tick(entries: $0, $1)
                }
            }
            .accessibilityLabel("Split entries waiting for a bank transaction")
        }
    }

    private var rows: some View {
        side("Bank transactions on this account", none: "None yet.", isEmpty: model.rows.isEmpty) {
            Table(model.rows, selection: $chosenRows) {
                SwiftUI.TableColumn("") { (row: MergeModel.Row) in
                    TickBox(
                        label: spoken("Bank transaction", row.name, row.date, row.amount),
                        isOn: model.isTicked(row: row.id)
                    ) { model.tick(rows: [row.id], $0) }
                }
                .width(20)
                SwiftUI.TableColumn("Date") { row in Text(day(row.date)) }.width(48)
                SwiftUI.TableColumn("Bank transaction") { row in
                    TwoLines(first: row.name, second: row.status)
                }
                SwiftUI.TableColumn("Amount") { row in amount(row.amount) }
                    .width(72).alignment(.trailing)
            }
            .onSpace {
                toggle(chosenRows, isTicked: model.isTicked(row:)) { model.tick(rows: $0, $1) }
            }
            .accessibilityLabel("Bank transactions on this account")
        }
    }

    private func side(
        _ title: String, none: String, isEmpty: Bool, @ViewBuilder table: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            table()
                .frame(height: 210)
                .overlay {
                    if isEmpty, !model.isReading, model.problem == nil {
                        Text(none).foregroundStyle(.secondary)
                    }
                }
        }
        .frame(maxWidth: .infinity)
    }

    private func toggle(
        _ chosen: Set<String>, isTicked: (String) -> Bool, tick: ([String], Bool) -> Void
    ) -> Bool {
        guard !chosen.isEmpty else { return false }
        tick(Array(chosen), !chosen.allSatisfy(isTicked))
        return true
    }

    private func day(_ day: LedgerDay?) -> String {
        guard let day else { return "" }
        return values.day(day, .monthAndDay)
    }

    private func amount(_ money: Money) -> some View {
        AmountText(money: money, currency: model.account.currency)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func spoken(_ kind: String, _ name: String, _ date: LedgerDay?, _ amount: Money)
        -> String
    {
        "\(kind) \(name), \(day(date)), "
            + values.spokenMoney(amount, currency: model.account.currency)
    }

    // MARK: Changes

    private func keep(_ id: String) {
        Task {
            do {
                try await UndoableWrite.irreversibly(in: window) { try await model.keep(id) }
            } catch is CancellationError {
            } catch { Alerts.show(error, title: "The entry was not kept.", in: window) }
        }
    }

    private func merge() async throws {
        // Taken now: another change of this window may still be ahead of it.
        let confirmed = try model.confirm()
        try await UndoableWrite.irreversibly(in: window) { try await model.merge(confirmed) }
    }
}

/// A name with what is to be said of it below, where there is no room beside it.
private struct TwoLines: View {
    let first: String
    let second: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(first)
            Text(second).font(.subheadline).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .help("\(first), \(second)")
    }
}
