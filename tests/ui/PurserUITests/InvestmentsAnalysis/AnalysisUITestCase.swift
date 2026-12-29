import XCTest

/// Performance and Allocation, found by what a person sees and by what VoiceOver says.
class AnalysisUITestCase: InvestmentsUITestCase {
    func openView(_ view: String, start: StartMode = .synthetic, page: String = "investments") {
        launch(start, page: page, scene: start == .synthetic ? "investments" : nil)
        XCTAssertTrue(window.waitForExistence(timeout: 30))
        choose("View", nil, view)
        XCTAssertTrue(period.waitForExistence(timeout: 30))
        // The app remembers what an earlier test chose.
        pick("3M", of: period)
        // It is far down in Allocation, and the click may have scrolled the page to it.
        scrollToTop()
    }

    var period: XCUIElement { control("investments.period") }
    var steps: XCUIElement { window.tables["performance.steps"].firstMatch }
    var breakdown: XCUIElement { window.tables["performance.breakdown"].firstMatch }
    var mix: XCUIElement { window.outlines["allocation.mix"].firstMatch }
    var location: XCUIElement { window.tables["allocation.location"].firstMatch }

    func control(_ name: String) -> XCUIElement {
        window.descendants(matching: .any)[name].firstMatch
    }

    func pick(_ title: String, of control: XCUIElement) {
        control.radioButtons[title].firstMatch.click()
    }

    /// Brings a part of the page into its window.
    func show(_ element: XCUIElement) {
        let page = window.scrollViews.containing(
            NSPredicate(format: "identifier == 'investments.period'")
        ).firstMatch
        for _ in 0..<14 where !(element.exists && window.frame.contains(element.frame)) {
            page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .scroll(byDeltaX: 0, deltaY: -180)
        }
    }

    /// Tab, until the control or one of its parts has the keyboard.
    func tab(
        to control: XCUIElement, or parts: XCUIElementQuery? = nil,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let focused = NSPredicate(format: "hasKeyboardFocus == true")
        for _ in 0..<40 {
            if control.exists, control.value(forKey: "hasKeyboardFocus") as? Bool ?? false {
                return
            }
            if let parts, parts.matching(focused).firstMatch.exists { return }
            app.typeKey(.tab, modifierFlags: [])
        }
        XCTFail("Tab does not reach \(control)", file: file, line: line)
    }

    /// Tab to the chart, Home to its first day and the arrow to the next. A chart does not say that
    /// it has the keyboard, and has its last day's words before anybody reads it.
    func read(_ chart: XCUIElement, saying words: String) {
        let last = chart.value as? String
        for _ in 0..<20 where chart.value as? String == last {
            app.typeKey(.tab, modifierFlags: [])
            app.typeKey(.home, modifierFlags: [])
        }
        let first = chart.value as? String ?? ""
        XCTAssertNotEqual(first, last)
        XCTAssertTrue(first.contains(words), first)
        app.typeKey(.rightArrow, modifierFlags: [])
        wait("the next day") { chart.value as? String != first }
        XCTAssertNotEqual(chart.value as? String, last)
    }

    func scrollToTop() {
        window.scrollViews.containing(
            NSPredicate(format: "identifier == 'investments.period'")
        ).firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .scroll(byDeltaX: 0, deltaY: 3_000)
    }

    /// The server keeps a target from one test to the next.
    func clearTarget() {
        choose("Account", "Holdings", "Set Target…")
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        let clear = sheet.buttons["mix.clear"].firstMatch
        (clear.exists ? clear : sheet.buttons["Cancel"].firstMatch).click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
    }

    func share(_ name: String) -> XCUIElement { sheet.textFields["mix.\(name)"].firstMatch }

    /// Types the four shares of a target.
    func type(_ shares: [(String, String)]) {
        for (name, share) in shares {
            self.share(name).click()
            app.typeKey("a", modifierFlags: .command)
            app.typeText(share)
        }
    }

    func setTarget() {
        choose("Account", "Holdings", "Set Target…")
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        type([("us_stocks", "55"), ("international_stocks", "25"), ("bonds", "15"), ("cash", "5")])
        sheet.buttons["Save"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
    }
}
