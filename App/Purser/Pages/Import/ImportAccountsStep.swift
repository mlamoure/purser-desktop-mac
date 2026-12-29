import AppKit
import PurserKit
import SwiftUI

/// The Accounts step: where each account of the file goes. What an account needs beyond its target
/// stands under the table, for the selected one.
struct ImportAccountsStep: View {
    let flow: ImportFlow
    let accounts: ImportAccountsTable

    var body: some View {
        @Bindable var flow = flow
        ImportTableStep {
            Text(flow.accountsSummary).fixedSize(horizontal: false, vertical: true)
            if !flow.notes.isEmpty { ImportNotes(notes: flow.notes, values: flow.values) }
            HStack(spacing: 12) {
                TextField("Filter accounts", text: $flow.accountFilter)
                    .accessibilityLabel("Filter accounts")
                    .frame(minWidth: 120, maxWidth: 220)
                Picker("Show", selection: $flow.showsOnlyNeeds) {
                    Text("Needs You (\(flow.needsYouCount))").tag(true)
                    Text("All").tag(false)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                if flow.isQuicken, flow.closedCount > 0 {
                    Toggle("Show closed accounts", isOn: $flow.showsClosed).fixedSize()
                }
                Spacer(minLength: 0)
            }
            ImportTableView(table: accounts.list, nodes: accounts.nodes)
                .frame(minHeight: ImportTableStep<EmptyView>.leastTable, maxHeight: .infinity)
                .border(Color(nsColor: .separatorColor))
            if let row = accounts.selectedRow,
                row.need != nil || row.hasDetails || row.hasLongOutcome
            {
                ImportAccountDetail(flow: flow, row: row)
            }
            if flow.isQuicken, flow.closedCount > 0 { closing }
        }
        .disabled(flow.isLocked)
    }

    private var closing: some View {
        Toggle(
            isOn: Binding {
                flow.request.closesClosed
            } set: { closes in
                flow.change { $0.closesClosed = closes }
            }
        ) {
            Text("Close the accounts Quicken marks closed")
            Text(
                "On Quicken's closing date, once they hold nothing "
                    + "(\(flow.values.count(flow.closedCount, "account"))). One with money left in "
                    + "it stays open and is listed after the import."
            )
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// What the server noticed while it read the file.
struct ImportNotes: View {
    let notes: [ImportNote]
    let values: Values

    var body: some View {
        ImportDisclosure(title: "\(values.count(notes.count, "note")) from reading the file") {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(notes.enumerated()), id: \.offset) { _, note in
                        Text(note.message).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 110)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The table of accounts, with a pop-up in each row.
@MainActor @Observable
final class ImportAccountsTable {
    let flow: ImportFlow
    @ObservationIgnored let list: ImportTable<ImportAccountRow>
    @ObservationIgnored private let cells = ImportTargetCells()

    init(flow: ImportFlow, defaults: UserDefaults) {
        self.flow = flow
        let cells = cells
        typealias Node = ImportNode<ImportAccountRow>
        let isQuicken = flow.isQuicken
        var name = TableColumn<Node>("account", isQuicken ? "Quicken account" : "File account") {
            guard let row = $0.row else { return $0.heading }
            return CellContent(
                row.account.label, secondary: row.kind, help: "\(row.account.label)\n\(row.kind)")
        }
        name.width = 170
        name.leastWidth = 148
        var target = TableColumn<Node>("target", "Into Purser account") {
            guard let row = $0.row else { return CellContent() }
            return CellContent(
                view: cells.cell(for: row, in: flow), copyText: ImportTargetCells.title(of: row))
        }
        target.width = 250
        target.leastWidth = 180
        var span = TableColumn<Node>("span", "History") { CellContent($0.row?.span ?? "") }
        span.width = 134
        span.leastWidth = 132
        var rows = TableColumn<Node>("rows", "Rows", kind: .amount) {
            CellContent($0.row?.rows ?? "")
        }
        rows.width = 48
        rows.leastWidth = 44
        list = ImportTable(
            name: isQuicken ? "import.accounts.quicken" : "import.accounts", label: "Accounts",
            defaults: defaults,
            columns: isQuicken ? [name, target, span, rows] : [name, target, rows],
            words: ("account", "accounts"), empty: "No accounts match this filter")
        list.table.spoken = { Self.words(for: $0) }
        list.onControl = { [cells] in cells.open($0) }
        list.onReturn = { [flow] in flow.canContinue ? flow.goOn() : NSSound.beep() }
    }

    var nodes: [ImportNode<ImportAccountRow>] {
        flow.accountGroups.map { group in
            .group(
                "\(group.group)", title: group.group.title, count: flow.values.number(group.count),
                needsPerson: group.group == .needsYou,
                lines: group.rows.map { .row($0.id, $0) })
        }
    }

    /// As it is now, not as it was when it was selected.
    var selectedRow: ImportAccountRow? {
        guard let id = list.selected.row?.id else { return nil }
        return flow.accountGroups.lazy.flatMap(\.rows).first { $0.id == id }
    }

    private static func words(for node: ImportNode<ImportAccountRow>) -> String {
        guard let row = node.row else { return "\(node.title), \(node.count)" }
        return [
            row.account.label, row.kind, row.need, "into " + ImportTargetCells.title(of: row),
            row.outcome, "\(row.rows) rows",
        ].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// What the selected account needs: why, its new name and type, where the bank feed takes over, and
/// whether its amounts are reversed.
struct ImportAccountDetail: View {
    let flow: ImportFlow
    let row: ImportAccountRow

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Text(row.account.label).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                if let need = row.need { Text(need).fixedSize(horizontal: false, vertical: true) }
                if row.chosen == .createNamed { naming }
                if row.hasLongOutcome {
                    Text(row.outcome).fixedSize(horizontal: false, vertical: true)
                }
                if !row.cutoffs.isEmpty || row.hasFreeCutoff { cutoff }
                if let flip = row.flip {
                    Toggle(
                        flip.title,
                        isOn: Binding {
                            flip.isOn
                        } set: {
                            flow.setFlipsSigns($0, of: row.account)
                        })
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
        .id(row.id)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Details of \(row.account.label)")
    }

    private var naming: some View {
        HStack {
            TextField(
                "Name",
                text: Binding {
                    row.newName
                } set: {
                    flow.nameNew(row.account, $0, type: row.newType)
                }, prompt: Text("New account's name")
            )
            .labelsHidden()
            .accessibilityLabel("New account's name")
            .frame(maxWidth: 240)
            Picker(
                "Type",
                selection: Binding {
                    row.newType
                } set: {
                    flow.nameNew(row.account, row.newName, type: $0)
                }
            ) {
                ForEach(ImportWords.accountTypes, id: \.self) {
                    Text(flow.values.choice(.accountType, $0)).tag($0)
                }
            }
            .accessibilityLabel("Type")
            .fixedSize()
        }
    }

    @ViewBuilder private var cutoff: some View {
        if let words = row.cutoffWords, words != row.need {
            Text(words).fixedSize(horizontal: false, vertical: true)
        }
        if row.hasFreeCutoff, let day = row.cutoff {
            HStack(spacing: 6) {
                Text("Rows from")
                DateFieldView(
                    value: Binding {
                        day
                    } set: {
                        flow.setCutoff($0, of: row.account)
                    }, today: flow.today ?? day
                )
                .disabled(flow.today == nil)
                .environment(
                    \.formField, FormFieldName(id: "cutoff", label: "First day of the bank feed"))
                Text("on are left to your bank feed.")
            }
        } else {
            Picker(
                "Import the file",
                selection: Binding {
                    row.cutoff
                } set: {
                    flow.setCutoff($0, of: row.account)
                }
            ) {
                ForEach(row.cutoffs, id: \.day) { Text($0.title).tag(Optional($0.day)) }
            }
            .pickerStyle(.radioGroup)
        }
    }
}
