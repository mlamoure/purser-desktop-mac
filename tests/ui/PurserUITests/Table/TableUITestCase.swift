import XCTest

/// The table kit in the gallery app, which shows it without a page or a server.
class TableUITestCase: PurserUITestCase {
    private var gallery: XCUIApplication?

    override var app: XCUIApplication! { gallery }

    override func tearDown() async throws {
        gallery?.terminate()
        gallery = nil
        try await super.tearDown()
    }

    /// Starts the gallery with one of `TableGallery`'s tables.
    func open(_ table: String, rows: Int? = nil, keep: Bool = false) {
        // Beside the test runner, which holds this bundle in Contents/PlugIns.
        var products = Bundle(for: TableUITestCase.self).bundleURL
        for _ in 0..<4 { products.deleteLastPathComponent() }
        let app = XCUIApplication(url: products.appending(path: "PurserGallery.app"))
        app.launchArguments += ["-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["GALLERY_TABLE"] = table
        app.launchEnvironment["GALLERY_ROWS"] = rows.map(String.init)
        app.launchEnvironment["GALLERY_KEEP"] = keep ? "1" : nil
        gallery = app
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(self.table.waitForExistence(timeout: 10))
    }

    var table: XCUIElement {
        app.descendants(matching: .any).matching(
            NSPredicate(
                format: "identifier BEGINSWITH 'gallery.' AND elementType IN %@",
                [
                    XCUIElement.ElementType.table.rawValue,
                    XCUIElement.ElementType.outline.rawValue,
                ])
        ).firstMatch
    }

    var said: String { app.staticTexts["gallery.said"].value as? String ?? "" }
    var status: String { app.staticTexts["table.status"].value as? String ?? "" }

    func cell(_ text: String) -> XCUIElement {
        table.staticTexts.matching(NSPredicate(format: "value == %@", text)).firstMatch
    }

    /// The nth line on screen, by its place in the table.
    func row(_ index: Int) -> XCUIElement {
        table.descendants(matching: table.elementType == .outline ? .outlineRow : .tableRow)
            .element(boundBy: index)
    }

    /// Waits for what the gallery or the table says, instead of for a time.
    func expect(
        _ read: @autoclosure () -> String, _ wanted: String, file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let end = Date(timeIntervalSinceNow: 5)
        while read() != wanted, Date() < end {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        XCTAssertEqual(read(), wanted, file: file, line: line)
    }

    func key(_ key: XCUIKeyboardKey, _ flags: XCUIElement.KeyModifierFlags = []) {
        app.typeKey(key, modifierFlags: flags)
    }
}
