import AppKit
import PurserKit
import SwiftUI

/// The first page: net worth, what waits for a decision, the month's spending, what is coming and
/// the newest transactions. Each group reads by itself, and leads to its own page.
final class OverviewPage: NSViewController, AttentionDeciding {
    private let session: AppSession
    private let navigator: any Navigator
    private let model: OverviewModel?
    let tables: OverviewTables
    private var attention: OverviewAttention?
    var decisions: AttentionDecisions? { attention?.decisions }
    let scroll = PageScroll()
    private var following: Task<Void, Never>?
    private var changes: Watch?

    init(route: Route, context: PageContext) {
        session = context.session
        navigator = context.navigator
        model = session.reads.map { OverviewModel(reads: $0, values: context.session.values) }
        tables = OverviewTables(
            values: { [session] in session.values }, defaults: session.preferences)
        super.init(nibName: nil, bundle: nil)
        attention = OverviewAttention(context: context, page: self)
        tables.go = { [navigator] in navigator.go($0) }
        tables.openInNewWindow = { [navigator] in navigator.openInNewWindow($0) }
        tables.onSelect = { [navigator] in navigator.pageChanged() }
        scroll.onEnd = { [navigator] in navigator.pageChanged() }
        changes = session.reads?.onChange { [tables] in tables.expect($0) }
        follow()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    isolated deinit { following?.cancel() }

    var links: OverviewLinks {
        OverviewLinks(navigator: navigator, view: { [weak self] in self?.view })
    }

    override func loadView() {
        guard let model, let reads = session.reads else {
            view = NSView()
            return
        }
        view = NSHostingView(
            rootView: OverviewView(
                session: session, reads: reads, model: model, tables: tables,
                attention: attention, scroll: scroll, links: links))
        view.setAccessibilityLabel(pageTitle)
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        model?.isPaused = false
        attention?.resume()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        model?.isPaused = true
        attention?.pause(isLeft: parent == nil)
        tables.catchUp()
    }

    private func follow() {
        struct Seen: Equatable, Sendable {
            let today: LedgerDay?
            let values: Values
            let isAdministrator: Bool

            static func == (a: Seen, b: Seen) -> Bool {
                a.today == b.today && a.isAdministrator == b.isAdministrator
                    && a.values.locale == b.values.locale
                    && a.values.timeZone == b.values.timeZone
            }
        }
        following = Task { [weak self, session] in
            let changes = Observations {
                Seen(
                    today: session.today, values: session.values,
                    isAdministrator: session.person?.isAdministrator == true)
            }
            for await seen in changes {
                guard let self else { return }
                model?.update(
                    today: seen.today, values: seen.values,
                    isAdministrator: seen.isAdministrator)
                tables.showAgain()
                navigator.pageChanged()
            }
        }
    }

    // MARK: Page

    var pageTitle: String { Route.overview.title }
    /// The server's day, which may not be the Mac's.
    var pageSubtitle: String? { session.today.map(session.values.weekdayDate) }
    var views: [PageView] { [] }
    var currentView: String?
    var toolbarCommands: [CommandID] { [.syncAllAccounts] }

    /// The list with the first items to decide has the keyboard, so the commands are its open item's.
    private var isDeciding: Bool { attention?.list.table.hasKeyboard == true }

    var agentAnchor: AgentAnchor? {
        if isDeciding, let anchor = decisions?.agentAnchor { return anchor }
        if let row = tables.focusedRow {
            var anchor: [String: JSONValue] = [
                "kind": "transaction", "transaction_id": .string(row.id),
            ]
            if let account = row.accountID { anchor["account_id"] = .string(account) }
            return AgentAnchor(label: row.name, anchor: .object(anchor))
        }
        return AgentAnchor(
            label: pageTitle,
            anchor: ["kind": "page", "route": "/", "title": .string(pageTitle)])
    }

    func search(_ text: String) {}

    // MARK: Commands

    func canPerform(_ command: CommandID) -> Bool {
        if isDeciding { return decisions?.canPerform(command) ?? false }
        return switch command {
        case .editTransaction: tables.focusedRow?.accountID != nil
        case .goToSchedule: tables.focusedRow?.scheduleID != nil
        default: false
        }
    }

    /// A transaction is edited in its register, which has the fields.
    func perform(_ command: CommandID) {
        if isDeciding { return decisions?.perform(command) ?? () }
        guard let row = tables.focusedRow else { return }
        switch command {
        case .editTransaction: tables.open(row)
        case .goToSchedule: tables.schedule(of: row).map(links.go)
        default: break
        }
    }
}

/// Where the page's links lead.
@MainActor struct OverviewLinks {
    let navigator: any Navigator
    /// The page, whose window a command starts from.
    let view: () -> NSView?

    func go(_ route: Route) { navigator.go(route) }

    /// A bar of the spending chart: its category on Spending, whose months are then the category's.
    func open(_ target: ChartTarget) {
        if case .category(let path) = target {
            go(.spending(category: path))
        } else {
            go(.spending)
        }
    }

    /// The account, whose chart opens with a forecast of 30 days.
    func forecast(_ account: AccountSummary) {
        go(.register(account.id, RegisterFilters(), forecast: OverviewModel.days))
    }

    func canPerform(_ command: CommandID) -> Bool {
        CommandCenter.shared.canPerform(command, from: view()?.window)
    }

    func perform(_ command: CommandID) {
        CommandCenter.shared.perform(command, from: view()?.window)
    }

    /// `account` is the bank account to map first.
    func open(_ step: SetupSteps.Step.Kind, account: String? = nil) {
        let pane =
            switch step {
            case .key: "security"
            case .feed, .map: "connections"
            case .agent: "agents"
            }
        SettingsRegistry.open(pane, step == .map ? account : nil)
    }
}
