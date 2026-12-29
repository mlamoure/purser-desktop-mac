import AppKit
import PurserKit
import SwiftUI
import UniformTypeIdentifiers

// What a person can do in the tax view. The menu bar acts on the selected row, a row's menu on the
// one it was opened on.

extension TaxController {
    /// The one row a command is about.
    private var current: TaxModel.Row? {
        let rows = selected
        return rows.count == 1 ? rows[0] : nil
    }

    private var canWrite: Bool { session.person?.canWrite == true }

    /// The account to import into: the selected row's, this page's, or the only one that a broker
    /// feeds.
    private var importAccount: String? {
        guard canWrite, !model.hasNoTaxable else { return nil }
        if let account = current?.account ?? place.account { return account }
        let sources = model.lotSources
        return sources.count == 1 ? sources[0].id : nil
    }

    func canPerform(_ command: CommandID) -> Bool {
        switch command {
        case .exportFile: model.canExport
        case .importLots: importAccount != nil
        case .whatIfISell: model.canSell
        case .useSelectionForFind: current?.symbol != nil
        default: false
        }
    }

    func commandStatus(_ command: CommandID) -> CommandStatus? {
        command == .exportFile ? CommandStatus(isRunning: model.isExporting) : nil
    }

    func perform(_ command: CommandID) {
        guard canPerform(command) else { return }
        switch command {
        case .exportFile: export()
        case .importLots:
            if let account = importAccount { importLots(of: account, symbol: current?.symbol) }
        case .whatIfISell: sell(current)
        case .useSelectionForFind:
            if let symbol = current?.symbol { navigator.search(for: symbol) }
        default: break
        }
    }

    // MARK: Sheets

    /// The estimate, for a holding or for whichever is chosen in it.
    func sell(_ row: TaxModel.Row? = nil) {
        guard let window = view.window else { return }
        let isOfHolding = row?.canEstimate == true || row?.lot != nil
        SellSheet.open(
            scope: model.scope, account: isOfHolding ? row?.account : nil,
            symbol: isOfHolding ? row?.symbol : nil, session: session, in: window)
    }

    func importLots(of account: String, symbol: String? = nil) {
        guard let window = view.window else { return }
        InvestmentSlots.importLots?(account, symbol, session, window)
    }

    // MARK: The file

    static func exportPanel(named name: String) -> NSSavePanel {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = name
        return panel
    }

    private func export() {
        guard let window = view.window else { return }
        let panel = Self.exportPanel(named: model.exportName)
        panel.beginSheetModal(for: window) { [weak self] answer in
            // Signing out ends the panel as Cancel does.
            guard answer == .OK, let file = panel.url else { return }
            self?.export(to: file)
        }
    }

    func export(to file: URL) {
        Task { [weak self, model] in
            do {
                // Readable by this person alone, as the server's file has it, byte for byte.
                try AuditModel.write(try await model.export(), to: file)
                AccessibilityNotification.Announcement("Exported").post()
            } catch is CancellationError {
            } catch {
                guard let window = self?.view.window else { return }
                Alerts.show(error, title: "The sales were not exported.", in: window)
            }
        }
    }

    // MARK: Rows

    /// The page of the holding.
    func open(_ row: TaxModel.Row, inTab: Bool = false) {
        guard let route = row.route else { return NSSound.beep() }
        if inTab { navigator.openInNewTab(route) } else { navigator.go(route) }
    }

    /// Everything a row says that its cells may cut short.
    func showDetails(of row: TaxModel.Row, in table: TaxLists.Table) {
        guard Self.hasDetails(row) else { return NSSound.beep() }
        let content = NSHostingController(rootView: TaxRowDetails(row: row))
        content.sizingOptions = [.preferredContentSize]
        table.showPreview(content, for: row.id)
    }

    private static func hasDetails(_ row: TaxModel.Row) -> Bool {
        row.cells.values.contains { $0.detail != nil || $0.reason != nil }
    }

    func menu(for rows: [TaxModel.Row]) -> NSMenu? {
        guard rows.count == 1, let row = rows.first else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        if let route = row.route {
            let navigator = navigator
            menu.addItem(ActionItem("Open Holding") { navigator.go(route) })
            menu.addItem(ActionItem("Open in New Tab") { navigator.openInNewTab(route) })
            menu.addItem(ActionItem("Open in New Window") { navigator.openInNewWindow(route) })
        }
        if Self.hasDetails(row), let table = lists.all.first(where: { $0.node(row.id) != nil }) {
            menu.addItem(
                ActionItem("Show Details") { [weak self, weak table] in
                    if let table { self?.showDetails(of: row, in: table) }
                })
        }
        if row.canEstimate || (row.needsLots && canWrite) {
            menu.addItem(.separator())
            if row.canEstimate {
                menu.addItem(ActionItem("What If I Sell…") { [weak self] in self?.sell(row) })
            }
            if row.needsLots, canWrite, let account = row.account {
                menu.addItem(
                    ActionItem("Import Lots…") { [weak self] in
                        self?.importLots(of: account, symbol: row.symbol)
                    })
            }
        }
        if let anchor = row.anchor {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            let center = CommandCenter.shared
            pointedAt = row
            defer { pointedAt = nil }
            for command in [CommandID.askAboutSelection, .haveAgentChange] {
                menu.addItem(
                    ActionItem(
                        center.title(of: command, from: view.window),
                        isEnabled: center.canPerform(command, from: view.window)
                    ) { [weak self] in self?.perform(command, about: anchor) })
            }
        }
        return menu.items.isEmpty ? nil : menu
    }

    func perform(_ command: CommandID, about anchor: AgentAnchor) {
        pointedAtAnchor = anchor
        CommandCenter.shared.perform(command, from: view.window)
        pointedAtAnchor = nil
    }
}

/// What the cells of a row say beside their figures, in full.
private struct TaxRowDetails: View {
    let row: TaxModel.Row

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(said, id: \.column) { column, words in
                VStack(alignment: .leading, spacing: 1) {
                    if column != .holding { Text(column.title) }
                    Text(words).foregroundStyle(.secondary)
                }
                .readAsOneText()
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
        .padding(16)
        .frame(width: 300, alignment: .leading)
    }

    private var title: String { (row.cells[.holding] ?? row.cells[.sold])?.text ?? "" }

    private var said: [(column: TaxColumn, words: String)] {
        TaxColumn.allCases.compactMap { column in
            (row.cells[column]?.reason ?? row.cells[column]?.detail).map { (column, $0) }
        }
    }
}
