import AppKit
import PurserKit
import SwiftUI

/// What Performance and Allocation have in common: a page of groups, with tables that the menu bar
/// and the agent ask for their selection.
class AnalysisController: NSViewController {
    let place: InvestmentPlace
    let accounts: InvestmentAccounts
    /// By the name their state is kept under.
    let lists: [String: any AnalysisSelection]
    var session: AppSession { place.context.session }
    var navigator: any Navigator { place.context.navigator }
    /// What a menu was opened on, while one of its commands is performed.
    private var pointedAt: (anchors: [AgentAnchor], holding: ClassifiedHolding?)?
    private var following: Task<Void, Never>?

    init(
        _ place: InvestmentPlace, accounts: InvestmentAccounts,
        lists: [String: any AnalysisSelection]
    ) {
        self.place = place
        self.accounts = accounts
        self.lists = lists
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    isolated deinit { following?.cancel() }

    /// Tells the window when what it says of the page is another.
    final func follow(_ canChange: @escaping @MainActor @Sendable () -> Bool) {
        struct Seen: Equatable, Sendable {
            let subtitle: String?
            let groups: [String]
            let canChange: Bool
        }
        following = Task { [weak self, accounts] in
            for await _ in Observations({
                Seen(
                    subtitle: accounts.subtitle, groups: accounts.groups, canChange: canChange())
            }) {
                guard let self else { return }
                navigator.pageChanged()
            }
        }
    }

    var subtitle: String? { accounts.subtitle }
    var groups: [String] { accounts.groups }

    // MARK: Selection

    private var focused: (any AnalysisSelection)? { lists.values.first { $0.hasKeyboard } }

    var agentAnchors: [AgentAnchor] { pointedAt?.anchors ?? focused?.anchors ?? [] }

    /// The one holding that Classify Holding is about.
    var holding: ClassifiedHolding? { pointedAt.map(\.holding) ?? focused?.holding }

    final func setUp<Column>(_ list: AnalysisList<Column>) {
        list.table.onSelect = { [weak self] _ in
            self?.view.window?.toolbar?.validateVisibleItems()
        }
        list.table.onOpen = { [weak self] row in
            guard let route = row.route else { return NSSound.beep() }
            if NSApp.currentEvent?.modifierFlags.contains(.command) == true {
                self?.navigator.openInNewTab(route)
            } else {
                self?.navigator.go(route)
            }
        }
        list.table.rowMenu = { [weak self] in self?.menu(for: $0) }
    }

    // MARK: Menus

    private final func menu<Column>(for rows: [AnalysisRow<Column>]) -> NSMenu? {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let one = rows.count == 1 ? rows[0] : nil
        if let route = one?.route {
            let what = if case .account = route { "Account" } else { "Holding" }
            let navigator = navigator
            menu.addItem(ActionItem("Open \(what)") { navigator.go(route) })
            menu.addItem(ActionItem("Open in New Tab") { navigator.openInNewTab(route) })
            menu.addItem(ActionItem("Open in New Window") { navigator.openInNewWindow(route) })
        }
        let anchors = rows.compactMap(\.anchor)
        if one?.holding != nil { add([.classifyHolding], to: menu, anchors, one?.holding) }
        if !anchors.isEmpty { add([.askAboutSelection, .haveAgentChange], to: menu, anchors, nil) }
        return menu.items.isEmpty ? nil : menu
    }

    private final func add(
        _ commands: [CommandID], to menu: NSMenu, _ anchors: [AgentAnchor],
        _ holding: ClassifiedHolding?
    ) {
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        let center = CommandCenter.shared
        pointedAt = (anchors, holding)
        defer { pointedAt = nil }
        for command in commands {
            menu.addItem(
                ActionItem(
                    center.title(of: command, from: view.window),
                    isEnabled: center.canPerform(command, from: view.window)
                ) { [weak self] in self?.perform(command, about: anchors, holding) })
        }
    }

    /// Performs a command as if this were selected.
    final func perform(
        _ command: CommandID, about anchors: [AgentAnchor], _ holding: ClassifiedHolding? = nil
    ) {
        pointedAt = (anchors, holding)
        CommandCenter.shared.perform(command, from: view.window)
        pointedAt = nil
    }

    // MARK: Going elsewhere

    /// Shows another view of the same page.
    final func show(view id: String) {
        (parent as? any Page)?.currentView = id
        navigator.pageChanged()
    }

    // MARK: State

    private struct State: Codable {
        var choices: [String: String]
        var lists: [String: Data]
    }

    final func state(_ choices: [String: String]) -> Data? {
        try? JSONEncoder().encode(
            State(choices: choices, lists: lists.mapValues { $0.saveState() }))
    }

    /// Restores the tables, and answers the page's own choices.
    final func restore(_ data: Data) -> [String: String] {
        guard let state = try? JSONDecoder().decode(State.self, from: data) else { return [:] }
        for (name, list) in state.lists { lists[name]?.restoreState(list) }
        return state.choices
    }
}

/// A chart's own menu, with its period where it has one.
struct AskAboutChart: ViewModifier {
    let anchor: AgentAnchor?
    var accounts: InvestmentAccounts?
    let ask: (CommandID, AgentAnchor) -> Void
    @Environment(\.values) private var values

    func body(content: Content) -> some View {
        content.contextMenu {
            if let accounts {
                Picker("Period", selection: Bindable(accounts).span) {
                    ForEach(InvestmentPeriod.allCases, id: \.self) {
                        Text(values.chartRangeInWords($0.rawValue)).tag(
                            InvestmentAccounts.Span.period($0))
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                Divider()
            }
            if let anchor {
                Button("Ask About Selection…") { ask(.askAboutSelection, anchor) }
                Button("Have Agent Change…") { ask(.haveAgentChange, anchor) }
            }
        }
    }
}
