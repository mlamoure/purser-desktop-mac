import AppKit
import PurserKit

extension SpendingPage: CommandChecking {
    /// The choices of View › Period, beside Custom Dates.
    private static let presets: [CommandID: SpendingPeriod] = [
        .thisMonth: .thisMonth, .lastMonth: .lastMonth, .thisQuarter: .thisQuarter,
        .thisYear: .thisYear, .last12Months: .last12Months,
    ]

    func canPerform(_ command: CommandID) -> Bool {
        guard !model.isEmpty else { return false }
        return switch command {
        case .previousPeriod: model.step(forward: false) != nil
        case .nextPeriod: model.step(forward: true) != nil
        case .useSelectionForFind: selectedName != nil
        case .customDates: model.range != nil
        default: Self.presets[command] != nil
        }
    }

    func isOn(_ command: CommandID) -> Bool {
        command == .customDates
            ? model.query.period.isCustom : Self.presets[command] == model.query.period
    }

    func perform(_ command: CommandID) {
        switch command {
        case .previousPeriod, .nextPeriod:
            if let period = model.step(forward: command == .nextPeriod) { model.choose(period) }
        case .useSelectionForFind:
            if let selectedName { context.navigator.search(for: selectedName) }
        case .customDates: model.chooseCustomDates()
        default: if let period = Self.presets[command] { model.choose(period) }
        }
    }

    private var selectedName: String? {
        guard table.selection.count == 1, let row = table.selection.first else { return nil }
        switch row.kind {
        case .category, .payee(_?): return row.name
        case .own, .payee(nil), .note, .total: return nil
        }
    }

    // MARK: Rows

    /// The transactions a row adds up.
    func open(_ row: SpendingRow, inTab: Bool = false) {
        guard let route = model.transactions(of: row) else { return NSSound.beep() }
        if inTab { context.navigator.openInNewTab(route) } else { context.navigator.go(route) }
    }

    func menu(for rows: [SpendingRow]) -> NSMenu? {
        guard rows.count == 1, let row = rows.first, row.kind != .note else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let route = model.transactions(of: row)
        let navigator = context.navigator
        func add(_ title: String, _ go: @escaping (Route) -> Void) {
            menu.addItem(
                ActionItem(title, isEnabled: route != nil) { if let route { go(route) } })
        }
        add("View Transactions") { navigator.go($0) }
        add("View Transactions in New Tab") { navigator.openInNewTab($0) }
        add("View Transactions in New Window") { navigator.openInNewWindow($0) }
        menu.addItem(.separator())
        let anchor = model.anchor(of: row)
        let center = CommandCenter.shared
        for command in [CommandID.askAboutSelection, .haveAgentChange] {
            let window = view.window
            menu.addItem(
                ActionItem(
                    center.title(of: command, from: window),
                    isEnabled: anchor != nil && center.canPerform(command, from: window)
                ) { [weak self] in self?.ask(command, about: anchor) })
        }
        return menu
    }

    /// Performs a command of the agent on what a menu was opened on.
    func ask(_ command: CommandID, about anchor: AgentAnchor?) {
        guard let anchor else { return }
        pointedAt = anchor
        CommandCenter.shared.perform(command, from: view.window)
        pointedAt = nil
    }
}
