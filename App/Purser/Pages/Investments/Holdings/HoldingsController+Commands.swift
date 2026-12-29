import AppKit
import PurserKit
import SwiftUI

// What a person can do with the holdings. The menu bar acts on the selected row, a row's menu on
// the one it was opened on.

extension HoldingsController {
    /// The one row a command is about, an account's heading too.
    var current: HoldingsRow? {
        let rows = selected
        return rows.count == 1 ? rows[0] : nil
    }

    /// The position of that row, where it is the person's own to change.
    private var editable: EditablePosition? {
        guard let current, current.kind == .holding || current.kind == .sold else { return nil }
        return model.editable(current)
    }

    func canPerform(_ command: CommandID) -> Bool {
        switch command {
        case .addPosition: model.canEdit
        case .setQuantity, .recordBuy, .recordSplit, .closePosition:
            PositionActions.allows(command, on: editable)
        case .useSelectionForFind: current?.symbol != nil
        case .importLots: importAccount != nil
        case .whatIfISell: current.map(model.canEstimateSale) == true
        default: false
        }
    }

    /// The account of the page, or on Investments of the selected row.
    private var importAccount: String? {
        guard session.person?.canWrite == true else { return nil }
        guard let account = place.account else { return current?.account }
        return model.isAccountClosed ? nil : account
    }

    func isOn(_ command: CommandID) -> Bool { false }

    func perform(_ command: CommandID) {
        guard let window = view.window else { return }
        if command == .useSelectionForFind {
            if let symbol = current?.symbol { navigator.search(for: symbol) }
            return
        }
        guard canPerform(command) else { return }
        if command == .importLots, let account = importAccount {
            InvestmentSlots.importLots?(account, current?.symbol, session, window)
            return
        }
        if command == .whatIfISell, let account = current?.account, let symbol = current?.symbol {
            InvestmentSlots.whatIfISell?(account, symbol, session, window)
            return
        }
        guard let account = place.account else { return }
        if command == .closePosition, let editable {
            PositionActions.close(editable, in: window) { [model] in
                try await model.close(editable)
            }
        } else if let action = PositionActions.action(command) {
            PositionActions.show(
                action, account: account, position: action == .add ? nil : editable,
                session: session, in: window)
        }
    }

    // MARK: Rows

    /// The page of a holding, or of an account.
    func open(_ row: HoldingsRow, inTab: Bool = false) {
        guard let route = row.route else { return NSSound.beep() }
        if inTab { navigator.openInNewTab(route) } else { navigator.go(route) }
    }

    /// Everything a row says that its cell may cut short, and what its words mean.
    func showDetails(of row: HoldingsRow) {
        guard Self.hasDetails(row) else { return NSSound.beep() }
        let content = NSHostingController(rootView: RowDetails(row: row))
        content.sizingOptions = [.preferredContentSize]
        table.showPreview(content, for: row.id)
    }

    private static func hasDetails(_ row: HoldingsRow) -> Bool {
        !row.flags.isEmpty || row.detail != nil || row.cells.values.contains { $0.reason != nil }
    }

    func menu(for rows: [HoldingsRow]) -> NSMenu? {
        guard rows.count == 1, let row = rows.first else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        if let route = row.route {
            let what = row.kind == .account ? "Account" : "Holding"
            let navigator = navigator
            menu.addItem(ActionItem("Open \(what)") { navigator.go(route) })
            menu.addItem(ActionItem("Open in New Tab") { navigator.openInNewTab(route) })
            menu.addItem(ActionItem("Open in New Window") { navigator.openInNewWindow(route) })
        }
        if Self.hasDetails(row) {
            menu.addItem(ActionItem("Show Details") { [weak self] in self?.showDetails(of: row) })
        }
        if model.editable(row) != nil {
            menu.addItem(.separator())
            add([.setQuantity, .recordBuy, .recordSplit, .closePosition], to: menu, about: row)
        }
        if let symbol = row.symbol, let account = row.account, model.canEstimateSale(of: row),
            let whatIf = InvestmentSlots.whatIfISell
        {
            menu.addItem(.separator())
            menu.addItem(
                ActionItem("What If I Sell…") { [weak self] in
                    guard let self, let window = view.window else { return }
                    whatIf(account, symbol, session, window)
                })
        }
        if row.anchor != nil {
            menu.addItem(.separator())
            add([.askAboutSelection, .haveAgentChange], to: menu, about: row)
        }
        return menu.items.isEmpty ? nil : menu
    }

    private func add(_ commands: [CommandID], to menu: NSMenu, about row: HoldingsRow) {
        let center = CommandCenter.shared
        pointedAt = row
        defer { pointedAt = nil }
        for command in commands {
            menu.addItem(
                ActionItem(
                    center.title(of: command, from: view.window),
                    isEnabled: center.canPerform(command, from: view.window)
                ) { [weak self] in self?.perform(command, about: row) })
        }
    }

    private func perform(_ command: CommandID, about row: HoldingsRow) {
        pointedAt = row
        CommandCenter.shared.perform(command, from: view.window)
        pointedAt = nil
    }

    func askAboutChart(_ command: CommandID) {
        pointedAtChart = true
        CommandCenter.shared.perform(command, from: view.window)
        pointedAtChart = false
    }
}

/// A row in full: its name, what its words mean, and why a figure is not known.
struct RowDetails: View {
    let row: HoldingsRow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name).font(.headline).accessibilityAddTraits(.isHeader)
                if let detail = row.detail { Text(detail).foregroundStyle(.secondary) }
            }
            ForEach(row.flags, id: \.self) { flag in
                VStack(alignment: .leading, spacing: 1) {
                    Label(
                        flag.words.prefix(1).uppercased() + flag.words.dropFirst(),
                        systemImage: flag.isWarning ? "exclamationmark.triangle" : "info.circle")
                    Text(flag.meaning).foregroundStyle(.secondary)
                }
                .readAsOneText()
            }
            ForEach(unknown, id: \.column) { column, reason in
                VStack(alignment: .leading, spacing: 1) {
                    Text(column.title)
                    Text(reason).foregroundStyle(.secondary)
                }
                .readAsOneText()
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
        .padding(16)
        .frame(width: 300, alignment: .leading)
    }

    private var unknown: [(column: HoldingColumn, reason: String)] {
        HoldingColumn.allCases.compactMap { column in
            row.cells[column]?.reason.map { (column, $0) }
        }
    }
}
