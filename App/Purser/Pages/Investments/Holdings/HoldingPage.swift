import AppKit
import PurserKit
import SwiftUI

/// One holding of one account: its figures, how it did, its lots, what was realized and what is
/// still to vest.
final class HoldingPage: NSViewController, Page {
    let context: PageContext
    let model: HoldingPageModel
    let lists: HoldingLists
    let scroll = PageScroll()
    var session: AppSession { context.session }
    /// What a menu was opened on, while one of its commands is performed.
    var pointedAt: AgentAnchor?
    var pointedAtClosedLot: String?
    private var following: Task<Void, Never>?
    private var opening: Task<Void, Never>?

    init(route: Route, context: PageContext) {
        self.context = context
        guard case .holding(let account, let symbol) = route,
            let model = HoldingPageModel(
                account: account, symbol: symbol,
                choices: InvestmentChoices(preferences: context.session.preferences),
                session: context.session)
        else { fatalError("a page is only made while there is a server") }
        self.model = model
        lists = HoldingLists(defaults: context.session.preferences) { [weak model] in
            model?.change(onLot: $0.id)
        }
        super.init(nibName: nil, bundle: nil)
        lists.onSelect = { [weak self] in
            self?.view.window?.toolbar?.validateVisibleItems()
        }
        scroll.onEnd = { [navigator = context.navigator] in navigator.pageChanged() }
        lists.currency = { [model] in model.currency }
        lists.openLot = { [weak self] in self?.show(lot: $0, in: $1) }
        lists.lotMenu = { [weak self] in self?.menu(forLots: $0) }
        lists.closedMenu = { [weak self] in self?.menu(forClosed: $0) }
        lists.lots.spoken = { [model] row in
            let figures = row.spoken(
                LotColumn.allCases.map {
                    ($0, $0 == .benchmark ? model.lotBenchmark : $0.title)
                })
            return [figures, model.change(onLot: row.id)].compactMap(\.self)
                .joined(separator: ", ")
        }
        model.onGlow = { [weak lists] in lists?.lots.glow($0, isLit: $1) }
        lists.closed.spoken = { $0.spoken(ClosedLotColumn.allCases.map { ($0, $0.title) }) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    isolated deinit {
        following?.cancel()
        opening?.cancel()
    }

    // MARK: Views

    override func loadView() {
        view = NSHostingView(
            rootView: HoldingView(
                model: model, choices: model.choices, lists: lists, scroll: scroll,
                session: session,
                actions: HoldingView.Actions(
                    go: { [context] in context.navigator.go($0) },
                    perform: { [weak self] in
                        CommandCenter.shared.perform($0, from: self?.view.window)
                    },
                    canPerform: { [weak self] in self?.canPerform($0) == true },
                    askAboutChart: { [weak self] command in
                        guard let self else { return }
                        ask(command, about: model.chartAnchor)
                    },
                    askForLots: askForLots,
                    importLots: slot(
                        InvestmentSlots.importLots.map { open in { open($0, $1, $2, $3) } }),
                    whatIfISell: slot(InvestmentSlots.whatIfISell),
                    change: { [weak self] in try await self?.change($0) })))
        view.setAccessibilityLabel(pageTitle)
    }

    /// Opens a sheet that another part of the app brings, about this holding.
    private func slot(
        _ open: ((_ account: String, _ symbol: String, AppSession, NSWindow) -> Void)?
    ) -> (() -> Void)? {
        open.map { open in
            { [weak self] in
                guard let self, let window = view.window else { return }
                open(model.account, model.symbol, session, window)
            }
        }
    }

    /// Asks the agent to read the broker's lot list, where there is an agent to ask.
    private var askForLots: (() -> Void)? {
        { [weak self] in
            guard let self, let anchor = model.anchor else { return }
            (view.window?.windowController as? MainWindowController)?.agentPane?
                .askForChange(HoldingPageModel.captureRequest, about: anchor)
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        model.start()
        struct Seen: Equatable, Sendable {
            let subtitle: String?
            let canEdit: Bool
        }
        following = Task { [weak self, model] in
            for await _ in Observations({
                Seen(subtitle: model.subtitle, canEdit: model.canEdit)
            }) {
                guard let self else { return }
                context.navigator.pageChanged()
            }
        }
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        model.resume()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        model.pause()
    }

    // MARK: Lots

    /// Shows a lot beside its row, once it is read: a popover that grows no longer points at it.
    func show(lot id: String, in place: any LotPlace) {
        let lot = model.lot(id)
        opening?.cancel()
        opening = Task { [weak self, weak place] in
            for await isThere in Observations({ lot.hasRead || lot.problem != nil }) where isThere {
                guard let self, let place, !Task.isCancelled else { return }
                let content = NSHostingController(
                    rootView: LotPopover(
                        lot: lot,
                        openSale: { [weak self] in self?.openSale($0) },
                        void: { [weak self] event in
                            guard let self, let window = view.window else { return }
                            PositionActions.void(in: window) { try await lot.void(event) }
                        }, change: { [weak self] in try await self?.change($0) }
                    )
                    .environment(\.values, session.values))
                content.sizingOptions = [.preferredContentSize]
                return place.showLot(content)
            }
        }
    }

    private func openSale(_ transaction: String) {
        context.navigator.go(.account(model.account, transaction: transaction))
    }

    /// A change that no one call takes back.
    private func change(_ run: @escaping @MainActor () async throws -> Void) async throws {
        guard let window = view.window else { return }
        try await UndoableWrite.irreversibly(in: window, run)
    }

    // MARK: The window

    var pageTitle: String { model.symbol }
    var pageSubtitle: String? { model.subtitle }
    var views: [PageView] { [] }
    var currentView: String? {
        get { nil }
        set {}
    }
    var toolbarCommands: [CommandID] { [] }

    /// The selected row of the table with the keyboard, or the holding.
    var agentAnchor: AgentAnchor? {
        if let pointedAt { return pointedAt }
        if lists.hasKeyboard(lists.lots), let row = lists.lots.selection.first,
            lists.lots.selection.count == 1, let anchor = row.anchor
        {
            return anchor
        }
        return model.anchor
    }

    func search(_ text: String) {}
}

extension HoldingPage: CommandChecking {
    /// The closed lot that Void is about.
    private var closedLot: FiguresRow<ClosedLotColumn>? {
        if let pointedAtClosedLot {
            return model.closedLotRows.first { $0.id == pointedAtClosedLot }
        }
        guard lists.hasKeyboard(lists.closed), lists.closed.selection.count == 1 else { return nil }
        return lists.closed.selection.first
    }

    func canPerform(_ command: CommandID) -> Bool {
        switch command {
        case .addPosition: model.canAddPosition
        case .setQuantity, .recordBuy, .recordSplit, .closePosition:
            model.canEdit && PositionActions.allows(command, on: model.editable)
        case .showClosedLots: model.hasLots
        case .voidClosedLot: closedLot?.canVoid == true
        case .importLots:
            model.hasRead && !model.isAccountClosed && session.person?.canWrite == true
        case .whatIfISell: model.canEstimateSale
        default: false
        }
    }

    func isOn(_ command: CommandID) -> Bool {
        command == .showClosedLots && model.showsClosedLots
    }

    func perform(_ command: CommandID) {
        guard canPerform(command), let window = view.window else { return }
        if command == .showClosedLots {
            model.showsClosedLots.toggle()
        } else if command == .importLots {
            InvestmentSlots.importLots?(model.account, model.symbol, session, window)
        } else if command == .whatIfISell {
            InvestmentSlots.whatIfISell?(model.account, model.symbol, session, window)
        } else if command == .voidClosedLot, let closedLot {
            PositionActions.void(in: window) { [model] in
                try await model.voidClosedLot(closedLot.id)
            }
        } else if command == .closePosition, let position = model.editable {
            PositionActions.close(position, in: window) { [model] in
                try await model.closePosition()
            }
        } else if let action = PositionActions.action(command) {
            PositionActions.show(
                action, account: model.account, position: action == .add ? nil : model.editable,
                session: session, in: window)
        }
    }

    // MARK: Menus of rows

    private func ask(_ command: CommandID, about anchor: AgentAnchor?) {
        guard let anchor else { return }
        pointedAt = anchor
        CommandCenter.shared.perform(command, from: view.window)
        pointedAt = nil
    }

    private func menu(forLots rows: [FiguresRow<LotColumn>]) -> NSMenu? {
        guard rows.count == 1, let row = rows.first, row.anchor != nil || row.lot != nil else {
            return nil
        }
        let menu = NSMenu()
        menu.autoenablesItems = false
        if let lot = row.lot {
            menu.addItem(
                ActionItem("Show Lot Details") { [weak self] in
                    guard let self else { return }
                    lists.lots.select(row.id, scroll: true)
                    show(lot: lot, in: lists.lots)
                })
            menu.addItem(.separator())
        }
        let center = CommandCenter.shared
        for command in [CommandID.askAboutSelection, .haveAgentChange] {
            menu.addItem(
                ActionItem(
                    center.title(of: command, from: view.window),
                    isEnabled: row.anchor != nil && center.canPerform(command, from: view.window)
                ) { [weak self] in self?.ask(command, about: row.anchor) })
        }
        return menu
    }

    private func menu(forClosed rows: [FiguresRow<ClosedLotColumn>]) -> NSMenu? {
        guard rows.count == 1, let row = rows.first else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(
            ActionItem("Void Closed Lot…", isEnabled: row.canVoid) { [weak self] in
                self?.pointedAtClosedLot = row.id
                self?.perform(.voidClosedLot)
                self?.pointedAtClosedLot = nil
            })
        return menu
    }
}
