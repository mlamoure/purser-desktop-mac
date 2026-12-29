import XCTest

/// The Transactions page, found by what a person sees on it.
class TransactionsUITestCase: PurserUITestCase {
    /// Opens the page and waits for its rows.
    func open(
        _ start: StartMode = .synthetic, page: String = "transactions",
        rows: Int = 300
    ) {
        // Each question about the window reads every row there is: only one test needs them all.
        launch(start, page: page, environment: ["PURSER_SYNTHETIC_ROWS": "\(rows)"])
        XCTAssertTrue(table.waitForExistence(timeout: 30))
        wait("the rows") { !status.isEmpty && !status.hasPrefix("0") }
    }

    var table: XCUIElement {
        app.windows.firstMatch.outlines.matching(
            NSPredicate(format: "identifier BEGINSWITH 'table.' OR label == 'Transactions'")
        ).firstMatch
    }

    var status: String { app.staticTexts["table.status"].value as? String ?? "" }

    func cell(_ text: String) -> XCUIElement {
        table.staticTexts.matching(NSPredicate(format: "value == %@", text)).firstMatch
    }

    /// A row, by what VoiceOver says for it.
    func line(_ words: String) -> XCUIElement {
        table.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", words)
        ).firstMatch
    }

    /// What is applied: a token names its filter and removes it.
    func token(_ words: String) -> XCUIElement {
        app.windows.firstMatch.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", words)
        ).firstMatch
    }

    func text(containing words: String) -> XCUIElement {
        app.windows.firstMatch.staticTexts.matching(
            NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", words, words)
        ).firstMatch
    }

    func wait(
        _ what: String, file: StaticString = #filePath, line: UInt = #line,
        until isTrue: () -> Bool
    ) {
        let end = Date(timeIntervalSinceNow: 20)
        while Date() < end {
            let asked = Date()
            if isTrue() { return }
            // A question about thousands of rows holds the app up for seconds. Asked without a
            // pause, they leave it no time to do what is waited for.
            let pause = max(0.1, Date().timeIntervalSince(asked))
            RunLoop.current.run(until: Date(timeIntervalSinceNow: pause))
        }
        XCTAssertTrue(isTrue(), "\(what); the status line says “\(status)”", file: file, line: line)
    }

    func choose(_ menu: String, _ item: String) {
        app.menuBars.menuBarItems[menu].click()
        app.menuBars.menuBarItems[menu].menuItems[item].firstMatch.click()
    }

    /// Types in the toolbar's search field, once it is open.
    func search(_ text: String) {
        app.typeKey("f", modifierFlags: .command)
        let field = app.searchFields.firstMatch
        var width = 0.0
        wait("the field is open") {
            defer { width = field.exists ? field.frame.width : 0 }
            return field.exists && width > 100 && field.frame.width == width
        }
        app.typeKey("a", modifierFlags: .command)
        app.typeText(text)
    }
}
