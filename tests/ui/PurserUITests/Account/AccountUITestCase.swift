import XCTest

/// An account's page, found by what a person sees on it.
class AccountUITestCase: PurserUITestCase {
    /// Opens the page and waits for its rows.
    func open(_ account: String, _ start: StartMode = .synthetic, row: String? = nil) {
        launch(start, page: "account:\(account)" + (row.map { ":\($0)" } ?? ""))
        XCTAssertTrue(register.waitForExistence(timeout: 20))
    }

    var register: XCUIElement {
        app.windows.firstMatch.outlines.matching(
            NSPredicate(format: "identifier BEGINSWITH 'register.'")
        ).firstMatch
    }

    var status: String { app.staticTexts["table.status"].value as? String ?? "" }

    func cell(_ text: String) -> XCUIElement {
        register.staticTexts.matching(NSPredicate(format: "value == %@", text)).firstMatch
    }

    /// A line of the register, by what VoiceOver says for it.
    func line(_ words: String) -> XCUIElement {
        register.descendants(matching: .any).matching(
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
        let end = Date(timeIntervalSinceNow: 10)
        while !isTrue(), Date() < end {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        }
        XCTAssertTrue(isTrue(), "\(what); the status line says “\(status)”", file: file, line: line)
    }

    func menu(_ title: String, _ item: String) -> XCUIElement {
        app.menuBars.menuBarItems[title].menuItems[item].firstMatch
    }
}
