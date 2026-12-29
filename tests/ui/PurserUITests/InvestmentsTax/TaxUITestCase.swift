import XCTest

/// The tax view and its sheets, on a household with a taxable account of every kind of lot.
class TaxUITestCase: InvestmentsUITestCase {
    static let taxable = "Taxable Brokerage"
    private var folder: URL!

    override func setUp() async throws {
        try await super.setUp()
        folder = FileManager.default.temporaryDirectory.appending(path: "lots-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let folder { try? FileManager.default.removeItem(at: folder) }
        try await super.tearDown()
    }

    func openTax(_ start: StartMode = .synthetic) {
        launch(start, page: "investments", scene: start == .synthetic ? "investments-tax" : nil)
        XCTAssertTrue(outline.waitForExistence(timeout: 30))
        choose("View", nil, "Tax")
        XCTAssertTrue(unsold.waitForExistence(timeout: 20))
        wait("the holdings") { row("Holding EXTM", in: unsold).exists }
    }

    // MARK: Parts

    var turning: XCUIElement { window.tables["tax.turning"].firstMatch }
    var unsold: XCUIElement { window.outlines["tax.unsold"].firstMatch }
    var sold: XCUIElement { window.tables["tax.sold"].firstMatch }
    var estimate: XCUIElement { sheet.descendants(matching: .any)["sell.figures"].firstMatch }

    /// A figure of the estimate, which is read together with its name.
    func estimated(_ figure: String) -> Bool {
        estimate.descendants(matching: .any).matching(.words(figure)).firstMatch.exists
    }

    func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    func see(_ words: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(text(words).waitForExistence(timeout: 15), words, file: file, line: line)
    }

    /// Chooses the year in the toolbar, or in the toolbar's own menu where it has no room for it.
    func pickYear(_ year: String) {
        let button = app.popUpButtons["tax.year"].firstMatch
        let more = window.toolbars.popUpButtons["more toolbar items"].firstMatch
        let end = Date(timeIntervalSinceNow: 10)
        while !button.exists, !more.exists, Date() < end {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        }
        guard !button.exists else { return pick(year, in: "tax.year") }
        XCTAssertTrue(more.exists, "the year is nowhere")
        more.click()
        let filter = more.menuItems["Filter"].firstMatch
        XCTAssertTrue(filter.waitForExistence(timeout: 5), more.debugDescription)
        filter.hover()
        let item = filter.menuItems[year].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), more.debugDescription)
        item.click()
    }

    func pick(_ title: String, in popUp: String) {
        let button = app.popUpButtons[popUp].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), popUp)
        button.click()
        // Its own menu: the menu bar has items of the same names.
        let item = button.menuItems[title].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), title)
        item.click()
    }

    func scrollPage(to element: XCUIElement) {
        let page = window.scrollViews["tax"].firstMatch
        for _ in 0..<15 where !(element.exists && page.frame.contains(element.frame)) {
            page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
                .scroll(byDeltaX: 0, deltaY: -150)
        }
    }

    // MARK: Files

    /// A recorded file of lots, on the test machine's disk.
    func file(_ name: String) throws -> URL {
        var products = Bundle(for: Self.self).bundleURL
        for _ in 0..<4 { products.deleteLastPathComponent() }
        let all = FileManager.default.enumerator(
            at: products.appending(path: "Purser.app"), includingPropertiesForKeys: nil)
        var found: URL?
        while found == nil, let next = all?.nextObject() as? URL {
            if next.path.hasSuffix("InvestmentsTax/files.json") { found = next }
        }
        let recorded = try JSONDecoder().decode(
            [String: String].self,
            from: Data(contentsOf: XCTUnwrap(found, "the app has no recorded files")))
        let copy = folder.appending(path: "\(name).csv")
        try Data(XCTUnwrap(recorded[name], name).utf8).write(to: copy)
        return copy
    }

    /// The panel's own field for a path. The panel is a sheet on the sheet, or on the window.
    func chooseInPanel(_ path: String, button: String) {
        let choose = app.buttons.matching(NSPredicate(format: "title == %@", button)).firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 10), "no panel")
        app.typeKey("g", modifierFlags: [.command, .shift])
        pause(1)
        app.typeText(path)
        pause(1)
        app.typeKey(.return, modifierFlags: [])
        pause(1)
        wait("the panel can go on") { choose.exists && choose.isEnabled }
        app.typeKey(.return, modifierFlags: [])
        wait("the panel is gone") { !choose.exists }
    }

    func giveFile(_ name: String) throws {
        sheet.buttons["lots.file"].firstMatch.click()
        chooseInPanel(try file(name).path, button: "Choose")
    }

    // MARK: Keyboard

    /// Presses Tab until `control` has the keyboard.
    func tab(to control: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<40 {
            if control.exists, control.value(forKey: "hasKeyboardFocus") as? Bool ?? false {
                return
            }
            app.typeKey(.tab, modifierFlags: [])
        }
        XCTFail("Tab does not reach \(control)", file: file, line: line)
    }
}
