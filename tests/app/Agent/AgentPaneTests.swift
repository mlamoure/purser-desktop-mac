import AppKit
import SwiftUI
import Testing

@testable import PurserKit

/// The agent's commands and pane in a window that is never put on the screen, with an agent that
/// the test plays by hand.
@MainActor @Suite struct AgentPaneTests {
    /// A page with a table, and a selection of its own.
    private final class TestPage: NSViewController, Page {
        let context: PageContext
        let route: Route

        init(route: Route, context: PageContext) {
            self.route = route
            self.context = context
            super.init(nibName: nil, bundle: nil)
        }

        required init?(coder: NSCoder) { nil }

        var pageTitle: String { context.session.title(of: route) }
        var pageSubtitle: String? { nil }
        var views: [PageView] { [] }
        var currentView: String?
        var toolbarCommands: [CommandID] { [] }
        var agentAnchor: AgentAnchor? { selected.first }
        var agentAnchors: [AgentAnchor] { selected }
        var selected: [AgentAnchor] = []
        let field = NSTextField(string: "")
        override func loadView() {
            view = NSView()
            view.addSubview(field)
        }
        func saveState() -> Data? { nil }
        func restoreState(_ data: Data) {}
        func search(_ text: String) {}
        func canPerform(_ command: CommandID) -> Bool { false }
        func perform(_ command: CommandID) {}
    }

    private struct Bench {
        let session: AppSession
        let windows: MainWindows
        let controller: MainWindowController
        let pane: AgentPane
        let agent: SyntheticAgent
        @MainActor var model: AgentPaneModel { pane.model }
        @MainActor var page: TestPage? { controller.page as? TestPage }
    }

    private let first = AgentAnchor(
        label: "Transaction · Contoso", anchor: ["kind": "transaction", "transaction_id": "a"])
    private let second = AgentAnchor(
        label: "Transaction · Fabrikam", anchor: ["kind": "transaction", "transaction_id": "b"])

    private func bench(_ part: String = "manual") async throws -> Bench {
        let session = AppSession(
            options: LaunchOptions(environment: [
                "PURSER_SYNTHETIC": "1", "PURSER_SYNTHETIC_ROWS": "20",
                "PURSER_SYNTHETIC_AGENT": part,
            ]), openURL: { _ in })
        session.start()
        let windows = MainWindows(session: session, start: nil)
        let controller = MainWindowController(
            session: session, windows: windows, state: WindowState(.transactions),
            makePage: { TestPage(route: $0, context: $1) })
        await wait("shows the page") {
            controller.page != nil && session.agent.summary != nil
                && session.agent.hasReadThreads
        }
        return Bench(
            session: session, windows: windows, controller: controller,
            pane: try #require(controller.agentPane), agent: try #require(session.synthetic).agent)
    }

    private func wait(_ what: Comment, until isTrue: () -> Bool) async {
        #expect(await happens(isTrue), what)
    }

    private static let asking: [CommandID] = [
        .askAboutSelection, .haveAgentChange, .askAboutPage, .newThread,
    ]

    @Test func nothingCanBeAskedUntilAnAgentConnected() async throws {
        let bench = try await bench("never")
        for command in Self.asking { #expect(!bench.controller.canPerform(command)) }
        for command in [CommandID.toggleAgent, .requests, .connectAgent] {
            #expect(bench.controller.canPerform(command), "\(command)")
        }
        bench.controller.perform(.connectAgent)
        #expect(bench.model.screen == .connect && bench.controller.split.showsAgent)
        bench.agent.connect()
        await wait("asks") { bench.controller.canPerform(.askAboutSelection) }
        // It says that the agent connected before it goes.
        #expect(bench.model.screen == .connect)
    }

    @Test func whileTheToolsAreHiddenOnlyConnectingIsLeft() async throws {
        let bench = try await bench()
        bench.controller.perform(.toggleAgent)
        #expect(bench.controller.split.showsAgent)
        try await bench.session.agent.hideTools()
        await wait("puts the pane away") { !bench.controller.split.showsAgent }
        for command in Self.asking + [.requests, .toggleAgent, .addToQuestion] {
            #expect(!bench.controller.canPerform(command), "\(command)")
        }
        bench.controller.perform(.connectAgent)
        #expect(bench.controller.split.showsAgent)
        #expect(bench.controller.commandTitle(.toggleAgent) == "Hide Agent")
        #expect(bench.controller.canPerform(.toggleAgent), "it can still be put away")
    }

    @Test func aQuestionIsAboutTheSelectionElseThePage() async throws {
        let bench = try await bench()
        let page = try #require(bench.page)
        let draft = bench.model.draft(for: .transactions)
        bench.controller.perform(.askAboutSelection)
        #expect(draft.items.map(\.kind) == ["page"] && draft.items[0].label == page.pageTitle)
        page.selected = [first]
        bench.controller.perform(.haveAgentChange)
        #expect(draft.items == [first] && draft.mode == .change)
        #expect(!bench.controller.canPerform(.addToQuestion), "it is in it already")
        page.selected = [first, second]
        #expect(bench.controller.canPerform(.addToQuestion))
        bench.controller.perform(.addToQuestion)
        #expect(draft.items == [first, second])
        bench.controller.perform(.askAboutPage)
        #expect(draft.items.map(\.kind) == ["page"])
        // Another page has a question of its own, and this one is still here.
        draft.text = "Is this usual?"
        bench.controller.go(.spending)
        #expect(bench.model.draft(for: .spending).text.isEmpty)
        #expect(!bench.controller.canPerform(.addToQuestion))
        bench.controller.go(.transactions)
        #expect(bench.model.draft(for: .transactions) === draft && draft.hasWords)
    }

    @Test func anArrivingAnswerMovesNeitherFocusNorSelection() async throws {
        let bench = try await bench()
        let window = try #require(bench.controller.window)
        let page = try #require(bench.page)
        page.selected = [first]
        let route = bench.controller.route
        let sent = try await bench.session.agent.ask(
            .question, "Is this usual?", about: [first], on: route)
        bench.pane.show(thread: sent.id)
        window.layoutIfNeeded()
        #expect(window.makeFirstResponder(page.field))
        let focus = window.firstResponder
        bench.agent.claimNext()
        bench.agent.answer(sent.id, "It is.")
        await wait("shows the answer") {
            bench.model.conversation?.thread?.latestAnswer != nil
        }
        window.layoutIfNeeded()
        #expect(window.firstResponder === focus)
        #expect(bench.controller.route == route && page.selected == [first])
        // Nobody can see this window, so the answer is still new, and the toolbar counts it.
        await wait("counts it") { bench.controller.toolbar.askItem?.badge != nil }
        #expect(bench.session.agent.summary?.unseen == 1)
        bench.model.isOnScreen = true
        await wait("is seen") { bench.session.agent.summary?.unseen == 0 }
        await wait("counts none") { bench.controller.toolbar.askItem?.badge == nil }
    }

    @Test func newThreadPutsTheKeyboardInItsText() async throws {
        let bench = try await bench()
        let window = try #require(bench.controller.window)
        window.contentView?.layoutSubtreeIfNeeded()
        bench.controller.perform(.newThread)
        #expect(bench.model.screen == .newThread)
        await wait("is in the text") {
            window.contentView?.layoutSubtreeIfNeeded()
            return (window.firstResponder as? NSTextView)?.accessibilityLabel() == "Your message"
        }
        let text = try #require(window.firstResponder as? NSTextView)
        text.insertText("Hello", replacementRange: text.selectedRange())
        #expect(bench.model.draft(for: .transactions).text == "Hello")
        let draft = try #require(bench.model.newDraft)
        bench.model.send(draft, .question)
        await wait("opens the thread") { bench.model.conversation != nil }
        #expect(!draft.hasWords)
    }

    @Test func aLinkOpensItsPageOrSaysWhyNot() async throws {
        let bench = try await bench()
        bench.model.follow(AgentReference(kind: "account", id: "a-1", label: "Checking"))
        await wait("goes there") { bench.controller.route == .account("a-1", transaction: nil) }
        bench.model.follow(AgentReference(kind: "transaction", id: "gone", label: "Gone"))
        await wait("says why") { bench.model.linkProblem != nil }
    }

    /// macOS has every sign the app would draw, and the web's first suggestions among them.
    @Test func theAgentHasItsOwnIcon() async throws {
        for (icon, symbol) in AgentSymbols.byIcon {
            #expect(
                NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil,
                "\(icon): \(symbol)")
        }
        #expect(AgentSymbols.symbol(for: "terminal") == "terminal")
        #expect(AgentSymbols.symbol(for: nil) == AgentSymbols.standard)
        #expect(AgentSymbols.symbol(for: "an_unknown_one") == AgentSymbols.standard)
        let bench = try await bench()
        bench.agent.with { $0.icon = "memory" }
        bench.session.agent.readAgain()
        await wait("names it") { bench.session.agent.summary?.agent.icon == "memory" }
        func picture(_ icon: String?) throws -> Data {
            let view = NSHostingView(rootView: AgentIcon(icon: icon))
            view.frame = NSRect(x: 0, y: 0, width: 24, height: 24)
            view.layoutSubtreeIfNeeded()
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            return try #require(bitmap.tiffRepresentation)
        }
        #expect(try picture("memory") != picture(nil))
        #expect(try picture("an_unknown_one") == picture(nil))
    }

    /// Every view of the pane is laid out once: SwiftUI finds some mistakes only then.
    @Test func everyScreenLaysOut() async throws {
        let bench = try await bench("away")
        let store = bench.session.agent
        let sent = try await store.ask(.change, "Rename it", about: [first, second], on: .overview)
        func height(_ view: some View, width: CGFloat) -> CGFloat {
            let hosting = NSHostingView(rootView: view.frame(width: width))
            hosting.layoutSubtreeIfNeeded()
            return hosting.fittingSize.height
        }
        let draft = bench.model.draft(for: .transactions)
        draft.begin(.question, about: [first, second])
        await store.readQuestions()
        let popover = AgentAskView(
            model: bench.model, draft: draft, focus: TextFocus(), send: {}, cancel: {},
            showRequests: {})
        #expect((250...520).contains(height(popover, width: 400)))
        /// Nothing in the pane may need more than its least width: it would be cut off.
        func fits(_ what: String) {
            let hosting = NSHostingController(rootView: AgentPaneView(model: bench.model))
            func width(in room: CGFloat) -> CGFloat {
                hosting.sizeThatFits(in: CGSize(width: room, height: 700)).width
            }
            let least = PaneFit.agent.lowerBound
            #expect(width(in: least) == least, "\(what): \(width(in: least))")
        }
        bench.model.showRequests()
        fits("the requests")
        bench.model.showConnectSteps()
        fits("the connect steps")
        bench.model.showNewThread(draft, on: .transactions)
        fits("a new thread")
        bench.model.show(thread: sent.id)
        await wait("reads it") { bench.model.conversation?.thread != nil }
        fits("a request")
        // It does tell: the segments alone need more than this.
        #expect(
            NSHostingController(rootView: AgentPaneView(model: bench.model))
                .sizeThatFits(in: CGSize(width: 100, height: 700)).width > 200)
        let conversation = try #require(bench.model.conversation)
        await wait("reads its changes") { conversation.changes != nil }
        let sheet = AgentChangesView(model: bench.model, conversation: conversation, close: {})
        #expect(height(sheet, width: 620) > 100)
    }

    @Test func aRowsSignOpensItsRequest() async throws {
        let bench = try await bench()
        let sent = try await bench.session.agent.ask(
            .question, "Is this usual?", about: [first], on: .transactions)
        let column = AgentPin.column(session: bench.session) { (session, id: String) in
            session.agent.pins.thread(ofTransaction: id)
        } label: { _ in
            "Contoso"
        }
        await wait("is pinned") { column.cell("a").image != nil }
        #expect(column.cell("a").help == "Open agent request about Contoso")
        #expect(column.cell("b").image == nil && column.kind == .mark)
        AgentPin.open(sent.id, in: bench.controller.window)
        #expect(bench.model.conversation?.id == sent.id && bench.controller.split.showsAgent)
    }
}
