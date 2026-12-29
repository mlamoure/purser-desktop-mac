import AppKit
import SwiftUI
import Synchronization
import Testing

@testable import PurserKit

/// What must hold around keys, tokens and the server's text in the panes for connections,
/// categories, rules and prices.
@MainActor @Suite(.serialized) final class SettingsKeysTests {
    private final class Calls: Sendable {
        private let list = Mutex<[String]>([])
        var all: [String] { list.withLock { $0 } }
        func add(_ request: APIRequest) {
            list.withLock { $0.append("\(request.method) \(request.path)") }
        }
    }

    /// A pane works only as long as its window is there.
    private var windows: [NSWindow] = []
    private let calls = Calls()

    init() {
        Spoken.start()
    }

    private func wait(_ what: Comment, until isTrue: () -> Bool) async {
        #expect(await happens(isTrue), what)
    }

    private func session(_ change: (SyntheticBackend) -> Void = { _ in }) async -> AppSession {
        let session = AppSession(
            options: LaunchOptions(environment: [
                "PURSER_SYNTHETIC": "1", "PURSER_SYNTHETIC_ROWS": "20",
            ]), openURL: { _ in })
        if let backend = session.synthetic { change(backend) }
        session.start()
        await wait("signed in") {
            session.stage == .signedIn && session.person != nil
                && session.sync?.hasReadConnections == true
        }
        return session
    }

    /// An AI key and Plaid keys are saved. The calls that take them away are kept.
    private func withKeys() async -> AppSession {
        await session { [calls] backend in
            guard let config = backend.handler(of: "/config") else { return }
            backend.answer("/config") { request in
                if request.method != "GET" { calls.add(request) }
                let answer = try config(request).decode(JSONValue.self)
                return try .synthetic(
                    answer.with([
                        "ai_api_key_set": .bool(request.method == "GET"), "plaid_enabled": true,
                        "values": (answer["values"] ?? [:]).with(["ai_provider": "openai"]),
                    ]))
            }
            backend.answer("/plaid") { _ in
                try .synthetic([
                    "client_id_set": true, "secret_set": true, "configured": true,
                    "environment": "sandbox", "items": [], "sessions": [],
                ])
            }
            backend.answer("/plaid/keys") { request in
                calls.add(request)
                return try .synthetic(["client_id_set": false, "secret_set": false])
            }
        }
    }

    private func open<Pane: PaneHandling>(
        _ id: String, _: Pane.Type, _ session: AppSession
    ) throws -> (pane: Pane, window: NSWindow) {
        let registered = try #require(
            SettingsRegistry.panes(forAdministrator: true).first { $0.id == id })
        let controller = try #require(registered.make?(session) as? SettingsPaneController)
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        windows.append(window)
        // The window is never on the screen, so the pane is told that it shows.
        let keeper = try #require(controller.commands as? PaneKeeper<Pane>)
        keeper.follow(true)
        controller.view.layoutSubtreeIfNeeded()
        return (try #require(keeper.pane), window)
    }

    // MARK: What a window says

    private func ask(_ element: NSObject, _ name: String) -> Any? {
        let selector = NSSelectorFromString(name)
        guard element.responds(to: selector) else { return nil }
        return element.perform(selector)?.takeUnretainedValue()
    }

    private func elements(in element: Any?, depth: Int = 0) -> [NSObject] {
        guard depth < 40, let element = element as? NSObject else { return [] }
        let children = ask(element, "accessibilityChildren") as? [Any] ?? []
        return [element] + children.flatMap { elements(in: $0, depth: depth + 1) }
    }

    private func words(_ element: NSObject) -> [String] {
        ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"].compactMap {
            ask(element, $0) as? String
        }
    }

    private func press(_ title: String, in window: NSWindow) async throws {
        func button() -> NSObject? {
            elements(in: window.contentView).first {
                ask($0, "accessibilityRole") as? String == "AXButton" && words($0).contains(title)
            }
        }
        window.contentView?.layoutSubtreeIfNeeded()
        await wait("\(title) is there") { button() != nil }
        let found = try #require(button())
        let press = NSSelectorFromString("accessibilityPerformPress")
        #expect(found.responds(to: press))
        _ = found.perform(press)
    }

    /// Answers the question on a sheet, whose default is Cancel.
    private func answer(
        _ question: String, _ response: NSApplication.ModalResponse, on sheet: NSWindow
    ) async throws {
        await wait("it asks") { sheet.attachedSheet != nil }
        let alert = try #require(sheet.attachedSheet)
        func views<Kind: NSView>(_ view: NSView?, _: Kind.Type) -> [Kind] {
            guard let view else { return [] }
            return [view as? Kind].compactMap(\.self)
                + view.subviews.flatMap { views($0, Kind.self) }
        }
        #expect(views(alert.contentView, NSTextField.self).contains { $0.stringValue == question })
        #expect(
            views(alert.contentView, NSButton.self).first { $0.keyEquivalent == "\r" }?.title
                == "Cancel")
        sheet.endSheet(alert, returnCode: response)
    }

    // MARK: Secrets

    @Test func everySheetThatTakesAKeyStaysOffTheDisk() async throws {
        let session = await withKeys()
        let (connections, first) = try open("connections", ConnectionsPane.self, session)
        connections.add()
        #expect(try #require(first.attachedSheet).isRestorable == false)
        let (plaid, second) = try open("connections", ConnectionsPane.self, session)
        plaid.showPlaid()
        #expect(try #require(second.attachedSheet).isRestorable == false)
        let (categories, third) = try open("categories", CategoriesPane.self, session)
        await wait("the AI settings are read") { categories.model.ai != nil }
        categories.showProvider()
        #expect(try #require(third.attachedSheet).isRestorable == false)
        let (market, fourth) = try open("market-data", MarketPane.self, session)
        await wait("the price settings are read") { market.model.settings != nil }
        market.showStocks()
        #expect(try #require(fourth.attachedSheet).isRestorable == false)
    }

    @Test func removingThePlaidKeysAsksFirst() async throws {
        let (pane, window) = try open("connections", ConnectionsPane.self, await withKeys())
        await wait("the keys are read") { pane.model.plaid?.canRemoveKeys == true }
        pane.showPlaid()
        let sheet = try #require(window.attachedSheet)
        try await press("Remove Keys…", in: sheet)
        try await answer("Remove the Plaid keys?", .alertSecondButtonReturn, on: sheet)
        await wait("the question is gone") { sheet.attachedSheet == nil }
        try await Task.sleep(for: .milliseconds(100))
        #expect(calls.all.isEmpty, "Cancel keeps them")
        try await press("Remove Keys…", in: sheet)
        try await answer("Remove the Plaid keys?", .alertFirstButtonReturn, on: sheet)
        await wait("they are removed") { calls.all == ["DELETE /plaid/keys"] }
    }

    @Test func clearingTheAIKeyAsksFirst() async throws {
        let (pane, window) = try open("categories", CategoriesPane.self, await withKeys())
        await wait("the key is read") { pane.model.ai?.hasKey == true }
        pane.showProvider()
        let sheet = try #require(window.attachedSheet)
        try await press("Clear Key…", in: sheet)
        try await answer("Clear the saved API key?", .alertSecondButtonReturn, on: sheet)
        await wait("the question is gone") { sheet.attachedSheet == nil }
        try await Task.sleep(for: .milliseconds(100))
        #expect(calls.all.isEmpty, "Cancel keeps it")
        try await press("Clear Key…", in: sheet)
        try await answer("Clear the saved API key?", .alertFirstButtonReturn, on: sheet)
        await wait("it is cleared") { calls.all.count == 1 }
    }

    // MARK: The server's text

    @Test func aRuleWithAnAddressInItIsNoLink() async throws {
        let match = "https://a.example.com [x](https://b.example.com)"
        let session = await session { backend in
            guard let rules = backend.handler(of: "/rules") else { return }
            backend.answer("/rules") { request in
                let list = try rules(request).decode(JSONValue.self).elements
                return try .synthetic(
                    .array(
                        list.map {
                            $0.with([
                                "predicate": .string("payee contains \"\(match)\""),
                                "sentence": .null,
                            ])
                        }))
            }
        }
        let (pane, window) = try open("rules", RulesPane.self, session)
        await wait("listed") { pane.table.table.numberOfRows > 0 }
        let rule = try #require(pane.table.row(atTableRow: 0))
        pane.table.select(rule.id, scroll: false)
        #expect(pane.selection?.stored.contains(match) == true)
        func said() -> [NSObject] {
            elements(in: window.contentView).filter { element in
                words(element).contains { $0.hasPrefix("As stored: ") }
            }
        }
        await wait("the rule's details are there") { !said().isEmpty }
        #expect(said().allSatisfy { words($0).contains { $0.contains(match) } })
        #expect(
            !elements(in: window.contentView).contains {
                ask($0, "accessibilityRole") as? String == "AXLink"
            })
    }

    // MARK: Signing out

    /// The Categories pane in the real Settings window.
    private func categories(in controller: SettingsWindowController) async throws -> CategoriesPane
    {
        let tabs = try #require(controller.window?.contentViewController as? NSTabViewController)
        let shown = try #require(
            tabs.tabViewItems.first { $0.label == "Categories" }?.viewController
                as? SettingsPaneController)
        // For its place in the window. The person's own last pane stays remembered.
        controller.window?.contentView?.addSubview(shown.view)
        let keeper = try #require(shown.commands as? PaneKeeper<CategoriesPane>)
        keeper.follow(true)
        let pane = try #require(keeper.pane)
        await wait("listed") { pane.table.table.numberOfRows > 5 }
        return pane
    }

    private func rename(_ pane: CategoriesPane, to name: String) async throws {
        let food = try #require(
            (0..<pane.table.table.numberOfRows).compactMap { pane.table.row(atTableRow: $0) }
                .first { $0.path == "expenses.food" })
        let editors = try #require(pane.table.editors?(food))
        (editors.cells["name"] as? NSTextField)?.stringValue = name
        try await editors.save()
    }

    @Test func theNextPersonIsOfferedNoUndoOfTheLastOnes() async throws {
        let controller = SettingsWindowController(session: await session())
        controller.update(true, true)
        let window = try #require(controller.window)
        windows.append(window)
        try await rename(try await categories(in: controller), to: "Eating")
        #expect(window.undoManager?.canUndo != true, "⌘Z is about typing only")
        // Whatever left a step, it goes with the person.
        window.undoManager?.registerUndo(withTarget: window) { _ in }
        #expect(window.undoManager?.canUndo == true)
        controller.update(false, false)
        #expect(window.undoManager?.canUndo == false && window.undoManager?.canRedo == false)
        controller.update(true, true)
        _ = try await categories(in: controller)
        #expect(window.undoManager?.canUndo == false && window.undoManager?.canRedo == false)
    }

    @Test func signingOutEndsTheSheetsThatTakeAKey() async throws {
        let controller = SettingsWindowController(session: await withKeys())
        controller.update(true, true)
        let window = try #require(controller.window)
        windows.append(window)
        let pane = try await categories(in: controller)
        await wait("the AI settings are read") { pane.model.ai != nil }
        pane.showProvider()
        #expect(window.attachedSheet != nil)
        controller.update(false, false)
        #expect(window.attachedSheet == nil)
    }
}
