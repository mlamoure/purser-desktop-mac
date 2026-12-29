import XCTest

/// Rows out to the Finder, the system's choices for sharing and the Services menu, and files in from
/// the Finder and on the Dock icon.
final class SharingTests: ImportUITestCase {
    private let finder = XCUIApplication(bundleIdentifier: "com.apple.finder")
    private var main: XCUIElement { app.windows.firstMatch }
    /// Files that come from the Finder.
    private var place: URL!
    /// Where rows go: this test may read what is there and not write to it.
    private let shared = URL(filePath: "/Users/Shared")

    override func setUp() async throws {
        try await super.setUp()
        place = FileManager.default.temporaryDirectory.appending(
            path: "purser-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let place { try? FileManager.default.removeItem(at: place) }
        try await super.tearDown()
    }

    private func pause(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds))
    }

    private func open(_ page: String) -> XCUIElement {
        launch(.synthetic, page: page, environment: ["PURSER_SYNTHETIC_ROWS": "40"])
        let table = main.outlines[page]
        XCTAssertTrue(table.outlineRows.element(boundBy: 4).waitForExistence(timeout: 20), page)
        return table
    }

    /// Selects the second row to the fourth.
    private func selectThree(_ table: XCUIElement) {
        table.outlineRows.element(boundBy: 1).click()
        XCUIElement.perform(withKeyModifiers: .shift) {
            table.outlineRows.element(boundBy: 3).click()
        }
        // A click before this could be the second of a double click.
        pause(1)
    }

    private func files() -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: shared, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
    }

    private func waitForFile(_ name: (String) -> Bool) throws -> [String] {
        let end = Date(timeIntervalSinceNow: 20)
        while Date() < end {
            if let file = files().first(where: { name($0.lastPathComponent) }),
                let text = try? String(contentsOf: file, encoding: .utf8), !text.isEmpty
            {
                return text.split(whereSeparator: \.isNewline).map(String.init)
            }
            pause(0.2)
        }
        return try XCTUnwrap(nil, "no such file in \(files().map(\.lastPathComponent))")
    }

    /// The Finder's window on a file's folder, beside Purser's.
    private func showInFinder(_ file: URL) -> XCUIElement {
        NSWorkspace.shared.activateFileViewerSelecting([file])
        let window = finder.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 15), finder.debugDescription)
        return window
    }

    /// A part of `window` that `other` does not cover.
    private func spot(on window: XCUIElement, besides other: XCUIElement) throws -> XCUICoordinate {
        let (frame, covered) = (window.frame, other.frame.insetBy(dx: -10, dy: -10))
        let found = [
            CGPoint(x: frame.maxX - 40, y: frame.maxY - 60),
            CGPoint(x: frame.minX + 40, y: frame.maxY - 60),
            CGPoint(x: frame.maxX - 40, y: frame.minY + 120),
            CGPoint(x: frame.minX + 40, y: frame.minY + 120),
        ].first { !covered.contains($0) }
        let point = try XCTUnwrap(found, "\(covered) covers \(frame)")
        return window.coordinate(withNormalizedOffset: .zero).withOffset(
            CGVector(dx: point.x - frame.minX, dy: point.y - frame.minY))
    }

    // MARK: Rows out

    func testRowsDraggedToTheFinderAreTheExportsRows() throws {
        let table = open("transactions")
        let name = "whole-\(UUID().uuidString.prefix(8))"
        let before = Set(files())
        // The export first, for its rows.
        app.typeKey("e", modifierFlags: [.command, .shift])
        let panel = main.sheets.firstMatch
        XCTAssertTrue(panel.buttons["Save"].waitForExistence(timeout: 20))
        app.typeKey("a", modifierFlags: .command)
        app.typeText(name)
        app.typeKey("g", modifierFlags: [.command, .shift])
        pause(1)
        app.typeText(shared.path + "/")
        pause(1)
        app.typeKey(.return, modifierFlags: [])
        pause(1)
        app.typeKey(.return, modifierFlags: [])
        let whole = try waitForFile { $0.hasPrefix(name) }

        selectThree(table)
        let count = table.outlineRows.count
        let export = try XCTUnwrap(files().first { $0.lastPathComponent.hasPrefix(name) })
        let window = showInFinder(export)
        // By the edge over its toolbar, until a part of it is beside Purser's window.
        let edge = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
            .withOffset(CGVector(dx: 0, dy: 6))
        edge.click(
            forDuration: 0.3,
            thenDragTo: edge.withOffset(
                CGVector(
                    dx: main.frame.maxX - window.frame.maxX + 250,
                    dy: main.frame.maxY - window.frame.maxY)))
        app.activate()
        let row = table.outlineRows.element(boundBy: 2)
        let from = row.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
        try from.click(forDuration: 0.5, thenDragTo: spot(on: window, besides: main))
        let dropped = try waitForFile { $0.hasPrefix("Transactions") }
        XCTAssertEqual(dropped, Array(whole[0...0] + whole[2...4]))
        XCTAssertEqual(
            Set(files()).subtracting(before).count, 2, "the export, and one file for all the rows")
        XCTAssertEqual(table.outlineRows.count, count, "no row went")
        finder.typeKey("w", modifierFlags: .command)
    }

    func testShareOffersTheSystemsChoices() throws {
        let table = open("transactions")
        let file = app.menuBars.menuBarItems["File"]
        file.click()
        XCTAssertFalse(file.menuItems["Share…"].isEnabled, "nothing is selected")
        app.typeKey(.escape, modifierFlags: [])
        selectThree(table)
        file.click()
        file.menuItems["Share…"].click()
        let choice = app.descendants(matching: .any).matching(
            NSPredicate(
                format: """
                    label CONTAINS 'AirDrop' OR title CONTAINS 'AirDrop' \
                    OR title BEGINSWITH 'Edit Extensions'
                    """)
        ).firstMatch
        let isThere = choice.waitForExistence(timeout: 15)
        capture("share")
        XCTAssertTrue(isThere, app.debugDescription)
        app.typeKey(.escape, modifierFlags: [])
        // It can be asked for again, from the menu of a row.
        // By its place: for a while the closed choices still count as lying over the rows.
        table.outlineRows.element(boundBy: 2)
            .coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)).rightClick()
        let item = table.menuItems["Share…"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), app.debugDescription)
        item.click()
        XCTAssertTrue(choice.waitForExistence(timeout: 15))
        app.typeKey(.escape, modifierFlags: [])
    }

    func testServicesTakeTheRows() throws {
        let table = open("transactions")
        let menu = app.menuBars.menuBarItems.element(boundBy: 1)
        func services() -> [String] {
            menu.click()
            let item = menu.menuItems["Services"]
            item.hover()
            pause(1.5)
            defer {
                app.typeKey(.escape, modifierFlags: [])
                app.typeKey(.escape, modifierFlags: [])
            }
            return item.menuItems.allElementsBoundByIndex.map(\.title).filter { !$0.isEmpty }
        }
        let before = services()
        selectThree(table)
        let after = services()
        XCTAssertGreaterThan(after.count, before.count, "\(before) then \(after)")
    }

    // MARK: Files in

    /// Drags a file from a Finder window to somewhere, and holds it there before it lets go.
    private func drag(
        _ name: String, holding: TimeInterval = 0,
        to target: (XCUIElement) throws -> XCUICoordinate
    ) throws {
        let shown = showInFinder(place.appending(path: name))
        let stem = String(name.prefix { $0 != "." })
        let icon = shown.descendants(matching: .any).matching(.words(stem, atStart: true))
            .firstMatch
        XCTAssertTrue(icon.waitForExistence(timeout: 15), finder.debugDescription)
        try icon.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click(
            forDuration: 1, thenDragTo: target(shown), withVelocity: .default,
            thenHoldForDuration: holding)
        finder.typeKey("w", modifierFlags: .command)
    }

    private func put(_ name: String, as other: String) throws {
        try FileManager.default.copyItem(at: file(name), to: place.appending(path: other))
    }

    func testFilesDroppedOnTheWindow() throws {
        try put("Example Bank export.csv", as: "bank.csv")
        try Data("!Type:Bank\nD12/01/2026\nT-5.00\nPHarbor Market\n^\n".utf8)
            .write(to: place.appending(path: "ledger.qif"))
        try Data("%PDF-1.4".utf8).write(to: place.appending(path: "paper.pdf"))
        launch(.synthetic)
        XCTAssertTrue(main.waitForExistence(timeout: 15))
        try drag("paper.pdf") { try spot(on: main, besides: $0) }
        XCTAssertFalse(window.waitForExistence(timeout: 4), "a PDF is no file to import")
        for name in ["bank.csv", "ledger.qif"] {
            try drag(name) { try spot(on: main, besides: $0) }
            XCTAssertTrue(window.waitForExistence(timeout: 10), "\(name) opened no window")
            XCTAssertTrue(
                window.staticTexts.matching(
                    NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", name, name)
                ).firstMatch.waitForExistence(timeout: 10), window.debugDescription)
            app.terminate()
            app.launch()
            XCTAssertTrue(main.waitForExistence(timeout: 15))
        }
    }

    func testFilesDroppedOnTheDockIcon() throws {
        try put("Example Bank export.csv", as: "bank.csv")
        try Data("%PDF-1.4".utf8).write(to: place.appending(path: "paper.pdf"))
        launch(.synthetic)
        XCTAssertTrue(main.waitForExistence(timeout: 15))
        let dock = XCUIApplication(bundleIdentifier: "com.apple.dock")
        let icon = dock.descendants(matching: .any).matching(
            NSPredicate(format: "title == 'Purser'")
        ).firstMatch
        XCTAssertTrue(icon.waitForExistence(timeout: 10), dock.debugDescription)
        // The test machines hide the Dock, and a hidden one takes a drop only beside its icons.
        let screen = NSScreen.screens.first?.frame.height ?? 0
        func toggleHiding() { finder.typeKey("d", modifierFlags: [.command, .option]) }
        toggleHiding()
        defer { toggleHiding() }
        wait("the Dock") { icon.frame.maxY <= screen }
        let middle = icon.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        try drag("paper.pdf", holding: 1) { _ in middle }
        XCTAssertFalse(window.waitForExistence(timeout: 4), "a PDF is no file to import")
        try drag("bank.csv", holding: 1) { _ in middle }
        XCTAssertTrue(window.waitForExistence(timeout: 15), "the drop opened no window")
    }

    /// The file waits for the person to sign in, and the Connect window asks them to.
    func testAFileOpenedWhileSignedOutWaits() throws {
        launch(.connect)
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 15))
        try openFile("Example Bank export.csv")
        XCTAssertFalse(window.waitForExistence(timeout: 4), "nobody is signed in")
        XCTAssertGreaterThan(app.windows.count, 0)
    }
}
