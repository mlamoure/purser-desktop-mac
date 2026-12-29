import AppKit
import SwiftUI
import Testing

@testable import PurserKit

/// The Import window, never put on the screen, on the recorded answers.
@MainActor @Suite(.serialized) final class ImportWindowTests {
    private var controllers: [ImportWindowController] = []
    private let folder = FileManager.default.temporaryDirectory
        .appending(path: "import-\(UUID().uuidString)")

    init() { Spoken.start() }

    isolated deinit {
        for controller in controllers { controller.close() }
        try? FileManager.default.removeItem(at: folder)
    }

    private func open(scene: String? = nil) async throws -> ImportWindowController {
        var environment = ["PURSER_SYNTHETIC": "1", "PURSER_SYNTHETIC_ROWS": "20"]
        environment["PURSER_SYNTHETIC_SCENE"] = scene
        let session = AppSession(
            options: LaunchOptions(environment: environment), openURL: { _ in })
        session.start()
        await wait("signed in") { session.stage == .signedIn && session.person != nil }
        let controller = ImportWindowController(session: session)
        controllers.append(controller)
        await wait("the lists") {
            !controller.flow.known.isEmpty && !controller.flow.categories.choices.isEmpty
        }
        layOut(controller)
        return controller
    }

    private func wait(_ what: Comment, until isTrue: () -> Bool) async {
        #expect(await happens(isTrue), what)
    }

    private func layOut(_ controller: ImportWindowController) {
        controller.window?.contentView?.layoutSubtreeIfNeeded()
    }

    /// A recorded file on the disk; a Quicken one as the package it is.
    private func file(_ name: String) throws -> URL {
        let files = FileManager.default
        let bytes = try SyntheticImport.bytes(of: name)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        guard name.hasSuffix(".quicken") else {
            try bytes.write(to: url)
            return url
        }
        try files.createDirectory(at: url, withIntermediateDirectories: true)
        try bytes.write(to: url.appending(path: "data"))
        return url
    }

    private func read(_ name: String, in controller: ImportWindowController) async throws {
        controller.take(try file(name))
        await wait("read") { controller.flow.source != nil && !controller.flow.isReading }
        await settle(controller)
    }

    private func settle(_ controller: ImportWindowController) async {
        await wait("counted") { !controller.flow.isCounting && !controller.flow.isReading }
        // What the tables show comes a turn after the views.
        for _ in 0..<5 {
            layOut(controller)
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private func views<Kind: NSView>(_: Kind.Type, in view: NSView?) -> [Kind] {
        guard let view else { return [] }
        return (view as? Kind).map { [$0] } ?? view.subviews.flatMap { views(Kind.self, in: $0) }
    }

    private func cells(_ controller: ImportWindowController) -> [ImportTargetCell] {
        views(ImportTargetCell.self, in: controller.window?.contentView)
    }

    /// The window keeps its least size once its views are there and it was made smaller.
    @Test func theWindowHasALeastSize() async throws {
        let controller = try await open()
        let window = try #require(controller.window)
        try await read("Household.quicken", in: controller)
        #expect(window.contentMinSize == ImportWindowController.minimumSize)
        #expect(window.contentView?.frame.size == ImportWindowController.defaultSize)
    }

    /// The first view of the window has the window's actions, not those from before it was made.
    @Test func theFirstStepsButtonsDoSomething() async throws {
        let controller = try await open()
        let window = try #require(controller.window)
        try await press("Paste Text…", in: window)
        await wait("the sheet") { window.attachedSheet != nil }
        window.attachedSheet.map(window.endSheet)
    }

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

    /// Presses a button of the views as an assistive app does: they have none of AppKit's.
    private func press(_ title: String, in window: NSWindow) async throws {
        func button() -> NSObject? {
            elements(in: window.contentView).first {
                ask($0, "accessibilityLabel") as? String == title
                    || ask($0, "accessibilityTitle") as? String == title
            }
        }
        window.contentView?.layoutSubtreeIfNeeded()
        await wait("\(title) is there") { button() != nil }
        let found = try #require(button())
        let press = NSSelectorFromString("accessibilityPerformPress")
        #expect(found.responds(to: press))
        _ = found.perform(press)
    }

    // MARK: Accounts

    @Test func theAccountsHaveAPopUpEachInTheirGroups() async throws {
        let controller = try await open()
        try await read("Household.quicken", in: controller)
        #expect(controller.flow.step == .accounts)
        let table = controller.screen.accounts.list.table
        #expect(table.table.numberOfRows > 8)
        #expect(table.row(atTableRow: 0)?.title == "Needs you")
        // The first that needs the person is selected, and says why.
        #expect(controller.screen.accounts.selectedRow?.id == "Joint Checking")
        #expect(controller.screen.accounts.selectedRow?.need != nil)

        let boat = try #require(
            cells(controller).first {
                $0.subviews.first?.accessibilityLabel()?.hasSuffix("for Boat") == true
            })
        boat.pick("Create New: Boat (Asset)")
        #expect(
            controller.flow.request.target(of: "Boat")
                == .create(name: "Boat", type: "property", path: nil))
    }

    @Test func aPopUpSurvivesANewCount() async throws {
        let controller = try await open()
        try await read("Example Bank export.csv", in: controller)
        let before = try #require(cells(controller).first)
        before.pick("Savings")
        await settle(controller)
        #expect(controller.flow.canContinue)
        #expect(cells(controller).first === before)
        controller.perform(.goForward)
        #expect(controller.flow.step == .review)
        #expect(controller.canPerform(.goBack))
        controller.perform(.goBack)
        #expect(controller.flow.step == .accounts)
    }

    // MARK: Categories

    @Test func aCategoryCountsOnceItsFieldIsLeft() async throws {
        let controller = try await open()
        try await read("Household.qif", in: controller)
        #expect(controller.flow.step == .categories)
        let fields = views(ImportCategoryCell.self, in: controller.window?.contentView)
        let cell = try #require(
            fields.first { $0.field.accessibilityLabel() == "??? goes to" })
        #expect(cell.text.isEmpty)
        cell.field.stringValue = "No cat"
        cell.take()
        #expect(cell.text.isEmpty, "a name that is none does not stay")
        cell.field.value = ":none"
        #expect(controller.flow.left(in: .categories) == 1, "not while it is typed")
        cell.take()
        #expect(controller.flow.left(in: .categories) == 0)
        await settle(controller)
        #expect(controller.flow.canContinue)
    }

    // MARK: The window

    @Test func anUnfinishedImportAsksBeforeItCloses() async throws {
        let controller = try await open()
        let window = try #require(controller.window)
        #expect(controller.windowShouldClose(window), "nothing is chosen yet")
        try await read("Example Bank export.csv", in: controller)
        #expect(!controller.windowShouldClose(window))
        await wait("the question") { window.attachedSheet != nil }
        #expect(ImportClosing(controller.flow).action == "Close Without Importing")
        window.attachedSheet.map { window.endSheet($0, returnCode: .alertSecondButtonReturn) }
        await settle(controller)
        #expect(controller.flow.source != nil)
        controller.close()
        #expect(controller.flow.source == nil, "the file is gone with the window")
    }

    @Test func anotherFileIsNotReadOverChoicesWithoutAsking() async throws {
        let controller = try await open()
        let window = try #require(controller.window)
        try await read("Example Bank export.csv", in: controller)
        controller.take(try file("Household.qif"))
        await wait("the question") { window.attachedSheet != nil }
        #expect(controller.flow.source?.name == "Example Bank export.csv")
        window.attachedSheet.map { window.endSheet($0, returnCode: .alertFirstButtonReturn) }
        await wait("the other file") { controller.flow.source?.name == "Household.qif" }
        await settle(controller)
    }

    @Test func voiceOverHearsWhatIsNew() async throws {
        let controller = try await open()
        let before = ImportSpeech(controller.flow)
        try await read("Household.qif", in: controller)
        let categories = ImportSpeech(controller.flow)
        #expect(categories.words(after: before) == "Step 3 of 4, Categories")
        controller.flow.go(to: .review)
        await settle(controller)
        let review = ImportSpeech(controller.flow)
        let words = review.words(after: categories)
        #expect(words.hasPrefix("Step 4 of 4, Review. "))
        #expect(words.contains("Decide this before the import: 1 category cannot be placed"))
        #expect(review.words(after: review).isEmpty)
    }

    @Test func aDropTakesOneFileOrAQuickenPackage() throws {
        let board = NSPasteboard(name: .init("import-test"))
        defer { board.releaseGlobally() }
        func dropped(_ urls: [URL]) -> URL? {
            board.clearContents()
            board.writeObjects(urls as [NSURL])
            return ImportDrop.file(on: board)
        }
        let (csv, quicken) = (
            try file("Example Bank export.csv"), try file("Household.quicken")
        )
        #expect(dropped([csv])?.lastPathComponent == csv.lastPathComponent)
        #expect(dropped([quicken])?.lastPathComponent == quicken.lastPathComponent)
        #expect(dropped([folder]) == nil)
        #expect(dropped([csv, quicken]) == nil)
        #expect(dropped([try #require(URL(string: "https://example.com/a.csv"))]) == nil)
    }

    // MARK: From a file to its result

    @Test func aFileGoesToItsResultAndNothingStaysToUndo() async throws {
        let controller = try await open()
        try await read("Example Bank export.csv", in: controller)
        cells(controller).first?.pick("Savings")
        await settle(controller)
        controller.perform(.goForward)
        await settle(controller)
        #expect(controller.flow.canImport)
        controller.screen.importNow()
        await wait("the result") { controller.flow.outcome != nil }
        await settle(controller)
        #expect(controller.windowShouldClose(try #require(controller.window)))
        #expect(!controller.canPerform(.goBack))
    }

    // MARK: Reading Review before the import

    private func pressReturn(
        _ controller: ImportWindowController, _ modifiers: NSEvent.ModifierFlags = []
    ) async throws {
        let window = try #require(controller.window)
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: "\r",
                charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        _ = window.performKeyEquivalent(with: event)
        await settle(controller)
    }

    private var readingPause: Duration { .seconds(NSEvent.doubleClickInterval + 0.3) }

    /// Continue, Count Again and Import stand in one place. Return goes on and counts, and never
    /// imports; the import's own key does nothing before Review can have been read.
    @Test(arguments: [false, true]) func returnNeverImports(afterANewCount: Bool) async throws {
        let controller = try await open()
        let flow = controller.flow
        try await read("Example Bank export.csv", in: controller)
        cells(controller).first?.pick("Savings")
        await settle(controller)
        try await pressReturn(controller)
        #expect(flow.step == .review)
        if afterANewCount {
            try await Task.sleep(for: readingPause)
            // An import in another window has ended, so this count is from before it.
            flow.session.imports.end()
            await settle(controller)
            #expect(flow.isStale)
            try await pressReturn(controller)
            #expect(!flow.isStale)
        }
        #expect(flow.canImport)
        try await pressReturn(controller, .command)
        #expect(!flow.isImporting && flow.outcome == nil, "nobody can have read it yet")
        try await Task.sleep(for: readingPause)
        try await pressReturn(controller)
        #expect(!flow.isImporting && flow.outcome == nil, "Return does not import")
        try await pressReturn(controller, .command)
        await wait("the result") { flow.outcome != nil }
    }

    /// The second click of a double click on Continue lands on Import.
    @Test func aSecondClickDoesNotImport() async throws {
        let controller = try await open()
        let window = try #require(controller.window)
        try await read("Example Bank export.csv", in: controller)
        cells(controller).first?.pick("Savings")
        await settle(controller)
        controller.perform(.goForward)
        try await press("Import 3 Transactions", in: window)
        await settle(controller)
        #expect(!controller.flow.isImporting && controller.flow.outcome == nil)
        try await Task.sleep(for: readingPause)
        try await press("Import 3 Transactions", in: window)
        await wait("the result") { controller.flow.outcome != nil }
    }

    // MARK: Leaving

    /// After a lost answer the import may still go in, so nothing says that it did not.
    @Test func afterALostAnswerNothingIsSaidToBeUnimported() {
        let lost = ImportClosing(isImporting: false, isLocked: false, lost: "Example.csv")
        #expect(lost.title == "Close while the import may still go in?")
        #expect(lost.detail.contains("may still go in"))
        #expect(!lost.detail.contains("Nothing"))
        let other = ImportReplacing(name: "Example.csv", isLost: true)
        #expect(other.detail.contains("may still go in"))
        #expect(!other.detail.contains("Nothing"))
        #expect(ImportReplacing(name: "Example.csv", isLost: false).detail.hasPrefix("Nothing of"))
    }

    @Test func quittingAsksAsClosingDoes() async throws {
        let controller = try await open()
        let window = try #require(controller.window)
        var replies: [Bool] = []
        func quit() -> NSApplication.TerminateReply {
            controller.askBeforeQuitting { replies.append($0) }
        }
        #expect(quit() == .terminateNow, "nothing is chosen yet")
        try await read("Example Bank export.csv", in: controller)
        #expect(quit() == .terminateLater)
        await wait("the question") { window.attachedSheet != nil }
        #expect(quit() == .terminateCancel, "it is being asked")
        window.attachedSheet.map { window.endSheet($0, returnCode: .alertSecondButtonReturn) }
        await wait("the answer") { replies == [false] }
        await settle(controller)
        #expect(quit() == .terminateLater)
        await wait("the question") { window.attachedSheet != nil }
        window.attachedSheet.map { window.endSheet($0, returnCode: .alertFirstButtonReturn) }
        await wait("the answer") { replies == [false, true] }
    }
}
