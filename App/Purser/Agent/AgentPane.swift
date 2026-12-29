import AppKit
import PurserKit
import SwiftUI

/// The agent's pane of one window, and the popover a question is asked in. It takes the agent's
/// commands wherever in the window the keyboard is.
///
/// Nothing that arrives moves the keyboard focus or the selection. Only a command of the person's
/// puts the focus in here.
final class AgentPane: NSViewController {
    let model: AgentPaneModel
    private let page: () -> (any Page)?
    private let popover = NSPopover()
    private var following: Task<Void, Never>?

    init(_ context: PageContext, _ page: @escaping () -> (any Page)?) {
        self.page = page
        model = AgentPaneModel(session: context.session)
        super.init(nibName: nil, bundle: nil)
        model.open = { [weak self] in
            self?.open($0, context.navigator, toHistory: $1)
        }
        model.newThread = { [weak self] in self?.beginThread() }
        model.confirmClearing = { [weak self] in self?.confirmClearing() }
        model.confirmHiding = { [weak self] in self?.confirmHiding() }
        model.showChanges = { [weak self] in self?.showChanges(of: $0) }
        model.leave = { [weak self] in self?.focusPage() }
        popover.behavior = .transient
        popover.delegate = self
        context.session.agent.onAnswer = { [session = context.session] _ in
            Self.announce("New answer from \(session.agent.name)")
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowChanged),
            name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        follow()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    isolated deinit { following?.cancel() }

    override func loadView() {
        let hosting = NSHostingView(rootView: AgentPaneView(model: model))
        // The split view decides how wide the pane is.
        hosting.sizingOptions = []
        hosting.setAccessibilityIdentifier("agent")
        hosting.setAccessibilityLabel("Agent")
        view = hosting
    }

    // MARK: The window

    private var store: AgentStore { model.store }
    private var split: MainSplitController? { parent as? MainSplitController }
    /// The pane's own view may be out of the window while the pane is hidden.
    private var controller: MainWindowController? {
        split?.viewIfLoaded?.window?.windowController as? MainWindowController
    }
    private var window: NSWindow? { controller?.window }

    /// An answer is seen once the person can see it, not when a hidden pane has it.
    @objc func windowChanged() {
        model.isOnScreen =
            split?.showsAgent == true && window?.occlusionState.contains(.visible) == true
    }

    private func showPane() {
        if let split, !split.showsAgent { split.toggleAgent() }
        windowChanged()
    }

    private func follow() {
        struct Seen: Equatable, Sendable {
            let reads: ObjectIdentifier?
            let unseen: Int
            let isEnabled: Bool
            let canAsk: Bool
        }
        following = Task { [weak self, session = model.session] in
            let changes = Observations {
                Seen(
                    reads: session.reads.map(ObjectIdentifier.init),
                    unseen: session.agent.summary?.unseen ?? 0,
                    isEnabled: session.agent.isEnabled, canAsk: session.agent.canAsk)
            }
            var reads: ObjectIdentifier?
            for await seen in changes {
                guard let self else { return }
                if seen.reads != reads {
                    reads = seen.reads
                    popover.close()
                    model.reset()
                }
                if !seen.canAsk { popover.close() }
                if !seen.isEnabled, model.screen != .connect, let split, split.showsAgent {
                    split.toggleAgent()
                }
                controller?.toolbar.showUnseen(seen.unseen)
            }
        }
    }

    private static func announce(_ words: String) {
        guard let app = NSApp else { return }
        NSAccessibility.post(
            element: app.mainWindow ?? app, notification: .announcementRequested,
            userInfo: [
                .announcement: words,
                // It waits for what is being spoken.
                .priority: NSAccessibilityPriorityLevel.low.rawValue,
            ])
    }

    private func focusPage() {
        guard let page = page(), let window else { return }
        window.makeFirstResponder(Self.table(in: page.view) ?? page.view)
    }

    // MARK: Asking

    /// The page's selection, or the page where nothing is selected.
    private func selection() -> [AgentAnchor] {
        let selected = page()?.agentAnchors ?? []
        return selected.isEmpty ? wholePage() : selected
    }

    private func wholePage() -> [AgentAnchor] {
        guard let controller, let page = page() else { return [] }
        return [
            .page(controller.route, title: page.pageTitle, filters: page.agentFilters)
        ]
    }

    private func ask(_ mode: AgentMode, about items: [AgentAnchor], atRow: Bool) {
        guard let controller, !items.isEmpty else { return }
        let draft = model.draft(for: controller.route)
        draft.begin(mode, about: items)
        show(draft, on: controller.route, atRow: atRow)
    }

    /// Begins a question about something that no page has selected, such as what a sheet shows.
    func askAbout(_ item: AgentAnchor) { ask(.question, about: [item], atRow: false) }

    /// Asks for a change in words that a page suggests. The person reads and sends them.
    func askForChange(_ words: String, about item: AgentAnchor) {
        askForChange(words, about: [item])
    }

    func askForChange(_ words: String, about items: [AgentAnchor]) {
        guard let controller else { return }
        let draft = model.draft(for: controller.route)
        draft.begin(.change, about: items)
        draft.fill(words)
        show(draft, on: controller.route, atRow: false)
    }

    private func addToQuestion() {
        guard let controller else { return }
        let draft = model.draft(for: controller.route)
        draft.add(page()?.agentAnchors ?? [])
        show(draft, on: controller.route, atRow: true)
    }

    private func show(_ draft: AgentDraft, on route: Route, atRow: Bool) {
        Task { [store] in await store.readQuestions() }
        let focus = TextFocus()
        focus.take()
        let ask = AgentAskView(
            model: model, draft: draft, focus: focus,
            send: { [weak self] in self?.send(draft, on: route) },
            cancel: { [weak self] in
                draft.cancel()
                self?.popover.close()
            },
            showRequests: { [weak self] in
                self?.popover.close()
                self?.showRequests()
            })
        let hosting = NSHostingController(rootView: ask)
        // The popover follows what is in it. Its first size is set here: at the first popover after
        // a start macOS 27 can leave the view at a size of its own, and its edges are cut off.
        hosting.sizingOptions = [.preferredContentSize]
        let content = hosting.view
        content.setFrameSize(
            hosting.sizeThatFits(in: CGSize(width: AgentAskView.width, height: 2_000)))
        popover.contentViewController = hosting
        guard let window, window.isVisible else { return }
        if atRow, let page = page(), let table = Self.table(in: page.view),
            let row = Self.selectedRow(in: table)
        {
            popover.show(relativeTo: row, of: table, preferredEdge: .maxY)
        } else if let ask = controller?.toolbar.askItem,
            window.toolbar?.isVisible == true, window.toolbar?.items.contains(ask) == true
        {
            popover.show(relativeTo: ask)
        } else if let view = page()?.view {
            // Without its button in the toolbar, under the toolbar's edge.
            let bounds = view.safeAreaRect
            let top = view.isFlipped ? bounds.minY : bounds.maxY - 1
            popover.show(
                relativeTo: NSRect(x: bounds.maxX - 60, y: top, width: 1, height: 1), of: view,
                preferredEdge: view.isFlipped ? .maxY : .minY)
        }
        // A popover gives the keyboard to its first control, which here would remove the item.
        content.window?.makeKey()
        focus.take()
    }

    private func send(_ draft: AgentDraft, on route: Route) {
        let mode = draft.mode ?? .question
        Task { [weak self, store] in
            let sent = await draft.send(with: store, mode, on: route)
            guard let self else { return }
            if let sent {
                popover.close()
                model.show(thread: sent)
                showPane()
            } else if draft.problem != nil, !popover.isShown {
                // It was closed meanwhile; the words are still there.
                show(draft, on: route, atRow: false)
            }
        }
    }

    static func table(in view: NSView) -> NSTableView? {
        if view.isHidden { return nil }
        if let table = view as? NSTableView { return table }
        for part in view.subviews {
            if let found = table(in: part) { return found }
        }
        return nil
    }

    /// The last selected row in sight.
    private static func selectedRow(in table: NSTableView) -> NSRect? {
        let seen = table.seenRect
        return table.selectedRowIndexes.reversed().lazy
            .map { table.rect(ofRow: $0).intersection(seen) }
            .first { $0.height > 4 }
    }

    // MARK: What the pane shows

    private func showRequests() {
        model.showRequests()
        showPane()
        model.listFocus += 1
    }

    /// Opens a request, from the agent's sign on a row for example.
    func show(thread id: String) {
        model.show(thread: id)
        showPane()
    }

    private func beginThread() {
        guard let controller else { return }
        let draft = model.draft(for: controller.route)
        if !draft.isOpen { draft.begin(draft.mode ?? .question, about: selection()) }
        Task { [store] in await store.readQuestions() }
        model.showNewThread(draft, on: controller.route)
        showPane()
        model.composerFocus.take()
    }

    private func open(
        _ destination: AgentDestination, _ navigator: any Navigator, toHistory: Bool
    ) {
        switch destination {
        case .page(let route):
            navigator.go(route)
            if toHistory, case .account(_, let transaction?) = route {
                (controller?.page as? AccountPage)?.showHistory(of: transaction)
            }
        case .settings(let pane): (NSApp.delegate as? AppDelegate)?.showSettings(pane: pane)
        }
    }

    // MARK: Questions and sheets

    private func confirmClearing() {
        guard let window, let count = store.summary?.queued, count > 0 else { return }
        Task { [store] in
            guard
                await Alerts.confirm(
                    AgentWords.clearQuestion(count), detail: "They are not sent to your agent.",
                    action: "Clear Queue", undoable: false, in: window)
            else { return }
            do { try await store.clearQueue() } catch {
                Alerts.show(error, title: "Could not clear the queue.", in: window)
            }
        }
    }

    private func confirmHiding() {
        guard let window else { return }
        Task { [weak self, store] in
            guard
                await Alerts.confirm(
                    "Hide the agent tools for everyone?",
                    detail: "You can turn them back on in Settings.", action: "Hide Agent Tools",
                    undoable: true, in: window)
            else { return }
            do {
                try await store.hideTools()
                if let split = self?.split, split.showsAgent { split.toggleAgent() }
            } catch { Alerts.show(error, title: "Could not hide the agent tools.", in: window) }
        }
    }

    private func showChanges(of conversation: AgentConversation) {
        guard let window else { return }
        AgentChangesSheet.show(conversation, model, in: window)
    }
}

extension AgentPane: NSPopoverDelegate {
    func popoverDidShow(_ notification: Notification) {
        // Named for VoiceOver after what it asks.
        popover.contentViewController?.view.window?.setAccessibilityLabel(
            AgentWords.title(.question, store.name))
    }
}

extension AgentPane: CommandHandling {
    private var isSignedIn: Bool { model.session.stage == .signedIn }

    func canPerform(_ command: CommandID) -> Bool {
        switch command {
        case .askAboutSelection, .haveAgentChange, .askAboutPage, .newThread:
            store.canAsk && page() != nil
        case .addToQuestion: canAdd
        case .requests: isSignedIn && store.isEnabled
        case .connectAgent: isSignedIn
        // While the tools are hidden the pane can only be put away.
        case .toggleAgent: store.isEnabled || split?.showsAgent == true
        default: false
        }
    }

    private var canAdd: Bool {
        guard store.canAsk, let controller, let page = page() else { return false }
        let draft = model.draft(for: controller.route)
        let selected = page.agentAnchors
        return draft.isOpen && !selected.isEmpty && draft.hasRoom(for: selected)
    }

    func commandTitle(_ command: CommandID) -> String? {
        guard command == .toggleAgent else { return nil }
        return split?.showsAgent == true ? "Hide Agent" : "Show Agent"
    }

    func perform(_ command: CommandID) {
        switch command {
        case .askAboutSelection: ask(.question, about: selection(), atRow: hasSelection)
        case .haveAgentChange: ask(.change, about: selection(), atRow: hasSelection)
        case .askAboutPage: ask(.question, about: wholePage(), atRow: false)
        case .addToQuestion: addToQuestion()
        case .newThread: beginThread()
        case .requests: showRequests()
        case .connectAgent:
            model.showConnectSteps()
            showPane()
        case .toggleAgent:
            split?.toggleAgent()
            windowChanged()
        default: break
        }
    }

    private var hasSelection: Bool { page()?.agentAnchors.isEmpty == false }
}
