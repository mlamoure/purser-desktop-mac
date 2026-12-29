import XCTest

/// The holdings, found by what a person sees and by what VoiceOver says.
class InvestmentsUITestCase: PurserUITestCase {
    static let plan = "Retirement Plan"
    static let ira = "Roth IRA"

    func openInvestments() {
        launch(.synthetic, page: "investments", scene: "investments")
        XCTAssertTrue(row("EXBD, ").waitForExistence(timeout: 30))
        // The app remembers what an earlier test chose.
        let grouping = app.radioButtons["Account"].firstMatch
        if grouping.exists { grouping.click() }
        let columns = app.popUpButtons["holdings.columns"].firstMatch
        if columns.value as? String != "Simple" {
            columns.click()
            app.menuItems["Simple"].firstMatch.click()
        }
        wait("the accounts") { row("Index Brokerage, ").exists && row("EXCO, ").exists }
    }

    func openAccount(_ name: String) {
        launch(.synthetic, page: "account:\(name)", scene: "investments")
        XCTAssertTrue(outline.waitForExistence(timeout: 30))
    }

    func openHolding(_ symbol: String, in account: String) {
        launch(.synthetic, page: "holding:\(account):\(symbol)", scene: "investments")
        XCTAssertTrue(lots.waitForExistence(timeout: 30))
    }

    var window: XCUIElement { app.windows.firstMatch }
    var title: String { window.title }
    var status: String { app.staticTexts["table.status"].value as? String ?? "" }
    var sheet: XCUIElement { app.sheets.firstMatch }

    var outline: XCUIElement {
        window.outlines.matching(NSPredicate(format: "identifier BEGINSWITH 'holdings'"))
            .firstMatch
    }
    var lots: XCUIElement { window.tables["holding.lots"].firstMatch }
    var closedLots: XCUIElement { window.tables["holding.closed"].firstMatch }

    /// A line, by the start of what VoiceOver says for it.
    func row(_ words: String, in place: XCUIElement? = nil) -> XCUIElement {
        (place ?? outline).descendants(matching: .cell).matching(
            NSPredicate(format: "label BEGINSWITH %@", words)
        ).firstMatch
    }

    func text(_ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(
            .words(words)
        ).firstMatch
    }

    func choose(_ menu: String, _ submenu: String? = nil, _ item: String) {
        let bar = app.menuBars.menuBarItems[menu]
        bar.click()
        if let submenu { bar.menuItems[submenu].firstMatch.hover() }
        let item = bar.menuItems[item].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.click()
    }

    /// Brings a part of a holding's page into its window.
    func scroll(to element: XCUIElement) {
        let page = window.scrollViews["holding"].firstMatch
        for _ in 0..<12 where !(element.exists && page.frame.contains(element.frame)) {
            page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
                .scroll(byDeltaX: 0, deltaY: -150)
        }
    }

    func field(_ name: String) -> XCUIElement { sheet.textFields["position.\(name)"].firstMatch }

    func wait(
        _ what: String, file: StaticString = #filePath, line: UInt = #line, until isTrue: () -> Bool
    ) {
        let end = Date(timeIntervalSinceNow: 15)
        while Date() < end {
            if isTrue() { return }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
        }
        XCTAssertTrue(isTrue(), "\(what); “\(title)”, “\(status)”", file: file, line: line)
    }

    func pause(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds))
    }
}
