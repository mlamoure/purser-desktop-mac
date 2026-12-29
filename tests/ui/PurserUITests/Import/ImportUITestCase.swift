import XCTest

/// What the tests of the Import window share: the recorded files, on the test machine's disk, and
/// ways to hand one to the app.
class ImportUITestCase: PurserUITestCase {
    /// The Import window has the name, and the main window its page's.
    var window: XCUIElement { app.windows["import"] }
    var sheet: XCUIElement { window.sheets.firstMatch }
    private var folder: URL!

    override func setUp() async throws {
        try await super.setUp()
        folder = FileManager.default.temporaryDirectory.appending(
            path: "import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let folder { try? FileManager.default.removeItem(at: folder) }
        try await super.tearDown()
    }

    /// The app the tests start, beside this test's own.
    private var purser: URL {
        var products = Bundle(for: Self.self).bundleURL
        for _ in 0..<4 { products.deleteLastPathComponent() }
        return products.appending(path: "Purser.app")
    }

    /// A recorded file, out of the app's own synthetic data. A Quicken one is the package it is on a
    /// Mac.
    func file(_ name: String) throws -> URL {
        let files = FileManager.default
        let recorded = name.replacingOccurrences(of: ".quicken", with: "-quicken.data")
        let all = files.enumerator(at: purser, includingPropertiesForKeys: nil)
        var found: URL?
        while found == nil, let next = all?.nextObject() as? URL {
            if next.lastPathComponent == recorded { found = next }
        }
        let source = try XCTUnwrap(found, "the app has no file \(recorded)")
        let copy = folder.appending(path: name)
        guard !files.fileExists(atPath: copy.path) else { return copy }
        guard name.hasSuffix(".quicken") else {
            try files.copyItem(at: source, to: copy)
            return copy
        }
        try files.createDirectory(at: copy, withIntermediateDirectories: false)
        try files.copyItem(at: source, to: copy.appending(path: "data"))
        return copy
    }

    /// As when the file is dropped on the app's icon in the Dock.
    func openOnDock(_ name: String) throws {
        try openFile(name)
        XCTAssertTrue(window.waitForExistence(timeout: 10))
    }

    func openFile(_ name: String) throws {
        let opened = expectation(description: "opened")
        NSWorkspace.shared.open(
            [try file(name)], withApplicationAt: purser,
            configuration: NSWorkspace.OpenConfiguration()
        ) { _, error in
            XCTAssertNil(error)
            opened.fulfill()
        }
        wait(for: [opened], timeout: 15)
    }

    /// Starts the app with a file.
    func start(_ name: String, scene: String? = nil) throws {
        launch(.synthetic, scene: scene)
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 15))
        try openOnDock(name)
    }

    /// Chooses a file in the open panel, by its path.
    func chooseInPanel(_ url: URL) {
        XCTAssertTrue(sheet.waitForExistence(timeout: 10), "no open panel")
        app.typeKey("g", modifierFlags: [.command, .shift])
        // The panel's own field for a path, which has the keyboard. In a machine that just started
        // it can lose some of what is typed.
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
        let path = app.textFields.matching(NSPredicate(format: "value == %@", url.path)).firstMatch
        app.typeText(url.path)
        if !path.waitForExistence(timeout: 5) {
            app.typeKey("a", modifierFlags: .command)
            app.typeText(url.path)
            XCTAssertTrue(path.waitForExistence(timeout: 15), app.debugDescription)
        }
        app.typeKey(.return, modifierFlags: [])
        let choose = sheet.buttons["Choose"].firstMatch
        wait("the file is found") { choose.exists && choose.isEnabled }
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
    }

    /// Opens the window with the command, without choosing a file.
    func startWithoutAFile() {
        launch(.synthetic)
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 15))
        app.typeKey("i", modifierFlags: [.command, .shift])
        XCTAssertTrue(sheet.waitForExistence(timeout: 10), "no open panel")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
    }

    // MARK: In the window

    /// Whether the window shows the words. They are looked for here and not by a query: a heading's
    /// value is a number, and a query that looks for words in it finds nothing.
    func shows(_ words: String) -> Bool {
        func has(_ element: any XCUIElementSnapshot) -> Bool {
            element.label.contains(words) || (element.value as? String)?.contains(words) == true
                || element.children.contains(where: has)
        }
        guard window.exists, let now = try? window.snapshot() else { return false }
        return has(now)
    }

    func see(_ words: String, file: StaticString = #filePath, line: UInt = #line) {
        wait("“\(words)” is not there", file: file, line: line) { shows(words) }
    }

    func wait(
        _ what: String, file: StaticString = #filePath, line: UInt = #line,
        until isTrue: () -> Bool
    ) {
        let end = Date(timeIntervalSinceNow: 15)
        while !isTrue(), Date() < end {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
        }
        XCTAssertTrue(isTrue(), what, file: file, line: line)
    }

    func popUp(_ account: String) -> XCUIElement {
        window.popUpButtons["Into Purser account for \(account)"]
    }

    func send(_ account: String, to title: String) {
        let popUp = popUp(account)
        XCTAssertTrue(popUp.waitForExistence(timeout: 10), account)
        popUp.click()
        popUp.menuItems[title].click()
        wait("\(account) goes to \(title)") { popUp.value as? String == title }
    }

    func press(_ button: String, file: StaticString = #filePath, line: UInt = #line) {
        let found = window.buttons[button].firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 15), button, file: file, line: line)
        wait("\(button) can be pressed", file: file, line: line) { found.isEnabled }
        found.click()
    }

    /// The Household's Quicken file, with everything decided, as far as Investments.
    func decideTheHousehold() {
        see("7 accounts, 3 need you")
        send("Old Savings", to: "Leave Out")
        send("Boat", to: "Create New: Boat (Asset)")
        press("Continue")
        placeTheOddCategory()
        press("Continue")
    }

    func placeTheOddCategory() {
        let field = window.comboBoxes["??? goes to"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.click()
        field.typeText("No category\r")
    }

    func nameThePlanFund() {
        let symbol = window.textFields["Symbol for EXAMPLE PLAN FUND"]
        XCTAssertTrue(symbol.waitForExistence(timeout: 10))
        symbol.click()
        symbol.typeText("EXPLAN")
        window.checkBoxes["I'll enter its prices"].click()
        press("Continue")
        see("Here is what the import will do")
    }

    /// Leaves the months that both accounts have already to what is there.
    func goByTheOverlaps() {
        for day in ["Dec 1", "Dec 22"] {
            press("Import Only What Is Older Than \(day), 2026")
            see("Your change needs a fresh count before the import.")
            press("Count Again")
            wait("it is counted") { self.window.buttons["Import 57 Transactions"].exists }
        }
    }

    /// What there is to do next, in the main window.
    func follow(_ link: String, file: StaticString = #filePath, line: UInt = #line) {
        let found = window.links[link].firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 15), link, file: file, line: line)
        found.click()
    }
}
