import AppKit
import SwiftUI
import Testing

@testable import PurserKit

/// Edit › Undo is about typing only, until the server has an undo of its own (DESIGN.md §6, M8): no
/// change that is saved leaves a step for ⌘Z.
@MainActor @Suite struct SavedChangesTests {
    // MARK: In the source

    /// Every change behind a form or a sheet too, which the walk below does not fill in.
    @Test func onlyTheKitKnowsHowToOfferAStep() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../..").standardized
        let step = try Regex(#"UndoableWrite\s*(\.init\s*)?\(|registerUndo|setActionName"#)
        let kit = "UndoableWrite.swift"
        var offering: [String] = []
        var count = 0
        for folder in ["App/Purser"] {
            let files = try #require(
                FileManager.default.enumerator(
                    at: root.appending(path: folder), includingPropertiesForKeys: nil))
            for case let file as URL in files where file.pathExtension == "swift" {
                count += 1
                let text = try String(contentsOf: file, encoding: .utf8)  // local file
                if text.contains(step) { offering.append(file.lastPathComponent) }
            }
        }
        #expect(count > 100)
        #expect(offering == [kit], "a page offers ⌘Z for a saved change")
    }

    // MARK: In the pages

    /// Counts the steps a window's undo list is given. What a field takes back is in its own list.
    @MainActor private final class Steps {
        private(set) var count = 0
        private var token: (any NSObjectProtocol)?

        init(_ window: NSWindow) {
            token = NotificationCenter.default.addObserver(
                forName: .NSUndoManagerDidOpenUndoGroup, object: window.undoManager, queue: nil
            ) { [weak self] _ in MainActor.assumeIsolated { self?.count += 1 } }
        }

        isolated deinit { if let token { NotificationCenter.default.removeObserver(token) } }
    }

    /// These show something else, or leave the window, and send no change to the server.
    private static let showing: Set<CommandID> = [
        .goBack, .goForward, .goTo, .goOverview, .goAttention, .goTransactions, .goSpending,
        .goBills, .goBudgets, .goInvestments, .goAccounts, .nextAccount, .previousAccount,
        .openInRegister, .goToSchedule, .viewForecast, .searchEveryAccount, .newWindow, .newTab,
        .importFile, .exportFile, .share, .pageSetup, .printPage, .nextView, .previousView,
        .toggleSidebar,
        .toggleAgent, .toggleBalanceChart, .showFilter, .showMemos, .showVoided,
        .showHiddenAccounts,
        .showClosedAccounts, .showEstimateDetails, .showClosedLots, .showHistory, .find,
        .useSelectionForFind, .thisMonth, .lastMonth, .thisQuarter, .thisYear, .last12Months,
        .customDates, .previousPeriod, .nextPeriod, .askAboutSelection, .haveAgentChange,
        .askAboutPage, .addToQuestion, .newThread, .requests, .connectAgent,
    ]

    /// After every other command has been tried: these take away what the others are about.
    private static let last: [CommandID] = [
        .voidTransaction, .delete, .closePosition, .voidClosedLot, .endSchedule, .deleteBudget,
        .archiveBudget, .hideAccount, .closeAccount,
    ]

    /// What used to offer a step. None of them asks in a form.
    private static let wanted: [Route.Kind: Set<CommandID>] = [
        .account: [.markCleared, .hideAccount], .transactions: [.markCleared],
        .attention: [.confirmMatch, .notThisOne], .accounts: [.hideAccount],
    ]

    private func session(_ kind: Route.Kind) async -> AppSession {
        let session = AppSession(
            connect: ConnectFlow(store: MemoryStore(), openURL: { _ in }),
            synthetic: SyntheticBackend(rows: 60, scene: kind == .holding ? .investments : nil),
            preferences: MemoryDefaults())
        session.start()
        #expect(
            await happens {
                session.today != nil && !session.accounts.isEmpty && session.person != nil
            }, "the session of \(kind)")
        return session
    }

    /// A page added to the registry without a place here fails the test.
    private func route(_ kind: Route.Kind, _ session: AppSession) throws -> Route {
        let account = try #require(session.accounts.first { $0.connection != nil })
        return switch kind {
        case .account: .account(account.id, transaction: nil)
        case .holding: .holding(account: InvestmentsHarness.stock, symbol: "EXCO")
        case .selection:
            .selection(TransactionSelection(ids: ["e736dbd8-8621-4f69-955d-d420ca80300a"]))
        // Rows that a person can mark, among others.
        case .transactions: .transactions(matching: TransactionFilters(account: account.id))
        default: try #require(Route.pages.first { $0.kind == kind }, "a route to \(kind)")
        }
    }

    private func table(in view: NSView?) -> NSTableView? {
        guard let view, !view.isHidden else { return nil }
        if let table = view as? NSTableView, table.numberOfRows > 0 { return table }
        return view.subviews.lazy.compactMap { self.table(in: $0) }.first
    }

    /// False when the page's table has no such line.
    private func select(_ line: Int, in view: NSView?) -> Bool {
        guard let table = table(in: view), line < table.numberOfRows else { return false }
        table.window?.makeFirstResponder(table)
        table.selectRowIndexes([line], byExtendingSelection: false)
        return true
    }

    private func hasOK(_ view: NSView?) -> Bool {
        (view as? NSButton)?.title == "OK" || view?.subviews.contains(where: hasOK) == true
    }

    private enum End {
        case done
        /// It asks in a form, which was closed.
        case form
        /// The server refused it, so it offers no step on any account. An alert with OK says so; a
        /// question has other words.
        case refused
    }

    /// Lets what a command began come to its end: agrees to a question, closes a form, and waits
    /// for the changes the window is sending.
    private func finish(_ page: (any Page)?, in window: NSWindow) async -> End {
        var end = End.done
        for _ in 0..<4 {
            try? await Task.sleep(for: .milliseconds(10))
            if window.attachedSheet == nil {
                try? await UndoableWrite.irreversibly(in: window) {}
                try? await Task.sleep(for: .milliseconds(5))
            }
            guard let sheet = window.attachedSheet else { break }
            #expect(sheet.undoManager?.canUndo != true)
            let isAlert = sheet.contentViewController == nil
            if !isAlert { end = .form } else if hasOK(sheet.contentView) { end = .refused }
            window.endSheet(sheet, returnCode: isAlert ? .alertFirstButtonReturn : .cancel)
        }
        // A row whose fields are open keeps the next command from it.
        (page as? any EditingPage)?.table.cancelEdit()
        if let text = window.firstResponder as? NSTextView {
            text.doCommand(by: #selector(NSResponder.cancelOperation))
        }
        return end
    }

    @Test(arguments: Route.Kind.allCases)
    func noCommandOfAPageLeavesAStep(_ kind: Route.Kind) async throws {
        try #require(PageRegistry.pages[kind] != nil)
        let session = await session(kind)
        let windows = MainWindows(session: session, start: nil)
        let controller = MainWindowController(
            session: session, windows: windows, state: WindowState(try route(kind, session)))
        let window = try #require(controller.window)
        let steps = Steps(window)
        window.layoutIfNeeded()
        _ = await happens {
            window.layoutIfNeeded()
            return table(in: controller.page?.view) != nil
        }

        let page = controller.page
        let wanted = Self.wanted[kind, default: []]
        // The rows can be there before what the menu knows of them, which is a read of its own.
        for command in wanted {
            #expect(
                await happens {
                    (0..<40).contains {
                        select($0, in: page?.view) && controller.canPerform(command)
                    }
                }, "\(command) of \(kind) is available")
        }
        var tried: [CommandID: Int] = [:]
        var done: Set<CommandID> = []
        let first = CommandID.allCases.filter {
            !Self.showing.contains($0) && !Self.last.contains($0)
        }
        for commands in [first, Self.last] {
            for line in 0..<40 {
                guard select(line, in: page?.view) || line == 0 else { break }
                // One row says it for a command, or six that the server refuses.
                for command in commands
                where !done.contains(command) && tried[command, default: 0] < 6 {
                    guard controller.canPerform(command) else { continue }
                    tried[command, default: 0] += 1
                    controller.perform(command)
                    switch await finish(page, in: window) {
                    case .done: done.insert(command)
                    // The form can be the command's before it, which came late: these get another row.
                    case .form where wanted.contains(command): break
                    case .form: tried[command] = 6
                    case .refused: break
                    }
                    try #require(steps.count == 0, "\(command) on line \(line) of \(kind)")
                    #expect(window.undoManager?.canUndo != true)
                    // Some lead to another page.
                    if controller.page !== page { controller.perform(.goBack) }
                    try #require(controller.page === page, "\(command) of \(kind)")
                    // What it changed can have put the rows elsewhere.
                    guard select(line, in: page?.view) || line == 0 else { break }
                }
            }
        }
        // What used to offer one was done, not refused.
        let missed = wanted.subtracting(done)
        #expect(missed.isEmpty, "\(kind) tried \(tried.keys.map(\.rawValue).sorted())")
        window.close()
    }

    /// The walk sees a step where there is one.
    @Test func aStepIsSeen() async throws {
        let window = NSWindow(
            contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let steps = Steps(window)
        try await UndoableWrite.irreversibly(in: window) {}
        #expect(steps.count == 0)
        try await UndoableWrite(name: "Change") {
        } reverse: {
        }.perform(in: window)
        #expect(steps.count > 0)
    }

    // MARK: Typing

    /// Edit › Undo as the menu shows it.
    private func undo(in window: NSWindow) -> (title: String, isOn: Bool) {
        let item = NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "")
        let isOn = window.validateMenuItem(item)
        return (item.title, isOn)
    }

    @Test func typingIsTakenBackWhileItsFieldIsEdited() async throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let field = NSTextField(string: "Contoso")
        field.frame = NSRect(x: 0, y: 0, width: 200, height: 22)
        window.contentView?.addSubview(field)
        #expect(!undo(in: window).isOn)
        window.makeFirstResponder(field)
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText(
            "Fabrikam", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        #expect(undo(in: window) == ("Undo Typing", true))
        // A change that is saved meanwhile does not forget what is being typed.
        try await UndoableWrite.irreversibly(in: window) {}
        #expect(undo(in: window).isOn)
        window.perform(Selector(("undo:")), with: nil)
        #expect(editor.string == "Contoso")
        editor.insertText("x", replacementRange: NSRange(location: 0, length: 0))
        window.makeFirstResponder(nil)
        #expect(undo(in: window) == ("Undo", false))
    }

    /// A message to the agent is a text of its own in the window, not a field.
    @Test func aMessagesTypingIsItsOwn() async throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(
            rootView: AgentTextView(
                text: .constant(""), label: "Message", identifier: "message", focus: TextFocus(),
                send: {}, cancel: {}))
        func text(in view: NSView?) -> NSTextView? {
            view as? NSTextView ?? view?.subviews.lazy.compactMap { text(in: $0) }.first
        }
        #expect(
            await happens {
                window.layoutIfNeeded()
                return text(in: window.contentView) != nil
            })
        let message = try #require(text(in: window.contentView))
        window.makeFirstResponder(message)
        message.insertText("Why?", replacementRange: NSRange(location: 0, length: 0))
        #expect(undo(in: window) == ("Undo Typing", true))
        try await UndoableWrite.irreversibly(in: window) {}
        #expect(undo(in: window).isOn, "a saved change does not forget what is being typed")
        window.makeFirstResponder(nil)
        #expect(undo(in: window) == ("Undo", false))
    }
}
