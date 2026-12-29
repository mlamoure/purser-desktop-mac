import AppKit
import PurserKit
import SwiftUI

/// Every decision that waits, grouped by type. The selected item is open where it stands, Return
/// runs its default button, and the next one opens.
final class AttentionPage: NSViewController, AttentionDeciding {
    let route: Route
    let context: PageContext
    let model: AttentionModel?
    let list = AttentionList()
    private(set) lazy var decisions = model.map {
        AttentionDecisions($0, context: context, page: self)
    }
    let filter = AttentionFilter()
    private lazy var filterButton = makeFilterButton()
    private lazy var tokens = makeTokens()
    private let stack = NSStackView()
    private var message: MessageView?
    private var shownMessage: String?
    private var following: Task<Void, Never>?
    private var shownHead: Head?

    var session: AppSession { context.session }

    /// What the window shows of the page around it.
    private struct Head: Equatable {
        let views: [PageView]
        let current: String?
        let subtitle: String?
        let open: String?
    }

    private struct Clock: Equatable, Sendable {
        let zone: TimeZone
        let today: LedgerDay?
        let canWrite: Bool?
    }

    init(route: Route, context: PageContext) {
        self.route = route
        self.context = context
        model = AttentionModel(session: context.session)
        super.init(nibName: nil, bundle: nil)
        if case .attentionItem(let type, let item) = route { model?.show(type: type, item: item) }
        list.onOpen = { [weak self] in
            self?.model?.open($0)
            self?.update()
        }
        list.table.sorting = self
        decisions?.serve(list)
        filter.onType = { [weak self] in
            self?.model?.filter(type: $0)
            self?.update()
        }
        filter.onAccount = { [weak self] in
            self?.model?.filter(account: $0)
            self?.update()
        }
        follow()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    isolated deinit { following?.cancel() }

    override func loadView() {
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        addChild(list)
        tokens.setContentHuggingPriority(.required, for: .vertical)
        for part in [tokens, list.view] { stack.addArrangedSubview(part) }
        NSLayoutConstraint.activate([
            tokens.leadingAnchor.constraint(equalTo: stack.leadingAnchor),
            list.view.leadingAnchor.constraint(equalTo: stack.leadingAnchor),
            list.view.trailingAnchor.constraint(equalTo: stack.trailingAnchor),
        ])
        stack.translatesAutoresizingMaskIntoConstraints = false
        view = NSView()
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        update()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        model?.resume()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if let window = view.window, window.firstResponder === window {
            window.makeFirstResponder(list.table)
        }
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        model?.pause()
        // Another page took its place: what was decided is no longer shown. A window that is only
        // hidden keeps it.
        if parent == nil { model?.forgetDecisions() }
    }

    private func makeFilterButton() -> NSView {
        NSHostingView(
            rootView: AttentionFilterButton(filter: filter).environment(\.values, session.values))
    }

    private func makeTokens() -> NSView {
        NSHostingView(
            rootView: AttentionTokens(filter: filter).environment(\.values, session.values))
    }

    // MARK: Following the model

    private func follow() {
        guard let model else { return }
        following = Task { [weak self, session] in
            let changes = Observations {
                // What the lines are made of; `update` reads it again.
                _ = (model.groups, model.openID, model.level, model.account, model.sort)
                _ = (model.failure, model.isChecking, model.accountChoices.count, model.type)
                return Clock(
                    zone: session.values.timeZone, today: session.today,
                    canWrite: session.person?.canWrite)
            }
            var before: Clock?
            for await now in changes {
                guard let self else { return }
                // The server's day and time zone can arrive after its first items.
                if let before, before != now { model.rebuild() }
                before = now
                update()
            }
        }
    }

    func update() {
        guard isViewLoaded, let model, let decisions else { return }
        list.values = session.values
        list.actions = decisions.makeActions()
        filter.show(model)
        tokens.isHidden = model.account == nil && model.type == nil
        let note = model.groups.isEmpty ? nil : model.clearLine
        list.show((note.map { [.note($0)] } ?? []) + decisions.lines)
        list.scrollBack(isRead: !model.groups.isEmpty && !model.groups.contains(where: \.isReading))
        showMessage(model)
        let head = Head(
            views: views, current: currentView, subtitle: pageSubtitle, open: model.openID)
        if head != shownHead {
            shownHead = head
            context.navigator.pageChanged()
        }
    }

    /// In the page's middle when there is no list.
    private func showMessage(_ model: AttentionModel) {
        let sentence: String? =
            if !model.groups.isEmpty {
                nil
            } else if let failure = model.failure {
                failure.sentence
            } else if model.isChecking {
                "Checking attention items…"
            } else {
                model.clearLine ?? "Nothing here now."
            }
        guard sentence != shownMessage else { return }
        shownMessage = sentence
        message?.removeFromSuperview()
        message = nil
        guard let sentence else { return }
        let new =
            model.failure == nil
            ? MessageView(sentence)
            : MessageView(sentence, button: "Try Again") { model.tryAgain() }
        new.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(new)
        NSLayoutConstraint.activate([
            new.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            new.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            new.topAnchor.constraint(equalTo: view.topAnchor),
            new.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        message = new
    }

    // MARK: Page

    var pageTitle: String { session.title(of: route) }

    var pageSubtitle: String? {
        guard let model, model.isCounted else { return nil }
        return session.values.count(model.count(.attention), "item", "items")
    }

    var views: [PageView] {
        guard let model else { return [] }
        return AttentionLevel.allCases.map { level in
            let name =
                switch level {
                case .all: "All"
                case .attention: "Needs Attention"
                case .recommendations: "Recommendations"
                case .done: "Done for You"
                }
            // All counts what Needs Attention counts, so it has no number of its own.
            let count = level == .all || !model.isCounted ? "" : " (\(model.count(level)))"
            return PageView(id: level.rawValue, title: name + count)
        }
    }

    var currentView: String? {
        get { model?.level.rawValue }
        set {
            guard let level = newValue.flatMap(AttentionLevel.init) else { return }
            model?.show(level)
            update()
        }
    }

    var toolbarCommands: [CommandID] { [] }
    var toolbarFilter: NSView? { filterButton }
    var filterPanel: NSViewController? {
        AttentionFilterButton(filter: filter).filterPanel(session.values)
    }

    var agentAnchor: AgentAnchor? { decisions?.agentAnchor }

    func canPerform(_ command: CommandID) -> Bool { decisions?.canPerform(command) ?? false }
    func perform(_ command: CommandID) { decisions?.perform(command) }

    /// The web's page has nothing to search.
    func search(_ text: String) {}
}

/// View › Sort By: the server's three orders.
extension AttentionPage: TableChoices {
    var columnChoices: [TableColumnChoice] { [] }

    var sortChoices: [TableColumnChoice] {
        AttentionSort.allCases.map {
            TableColumnChoice(
                id: $0.rawValue, title: $0.title, isShown: true, canHide: false, sortable: true)
        }
    }

    var sort: TableSort? {
        model.map { TableSort(column: $0.sort.rawValue, ascending: true) }
    }

    func toggleColumn(_ id: String) {}

    func sort(by id: String) {
        guard let order = AttentionSort(rawValue: id) else { return }
        model?.sort(order)
        update()
        context.navigator.pageChanged()
    }

    var canCopy: Bool { false }
}
