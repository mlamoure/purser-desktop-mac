import XCTest

/// The charts from the keyboard and the pointer, in the gallery.
final class ChartsTests: PurserUITestCase {
    private var gallery: XCUIApplication!

    /// The gallery is what these tests start and what `capture` takes a picture of.
    override var app: XCUIApplication! { gallery }

    private var window: XCUIElement { gallery.windows.firstMatch }
    private var chart: XCUIElement {
        window.descendants(matching: .any).matching(identifier: "chart").firstMatch
    }
    private var opened: XCUIElement { window.staticTexts["opened"] }
    private var asked: XCUIElement { window.staticTexts["asked"] }

    private func open(_ sample: String = "Balance") {
        // Beside this test's own app: …/PurserUITests-Runner.app/Contents/PlugIns/PurserUITests.xctest
        var products = Bundle(for: Self.self).bundleURL
        for _ in 0..<4 { products.deleteLastPathComponent() }
        gallery = XCUIApplication(url: products.appending(path: "PurserGallery.app"))
        gallery.launchArguments = [
            "-ApplePersistenceIgnoreState", "YES", "-AppleLocale", "en_US",
            "-GalleryChart", sample,
        ]
        gallery.launch()
        XCTAssertTrue(window.waitForExistence(timeout: 15))
        window.radioButtons["Charts"].firstMatch.click()
        XCTAssertTrue(opened.waitForExistence(timeout: 10))
    }

    private func key(_ key: XCUIKeyboardKey, _ modifiers: XCUIElement.KeyModifierFlags = []) {
        gallery.typeKey(key, modifierFlags: modifiers)
    }

    /// Puts the keyboard on the chart. The click opens a day, as any click does.
    private func focus() {
        XCTAssertTrue(chart.waitForExistence(timeout: 10))
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3)).click()
        key(.escape)
    }

    private func expect(
        _ element: XCUIElement, startsWith text: String, line: UInt = #line
    ) {
        let shown = NSPredicate(format: "value BEGINSWITH %@ OR label BEGINSWITH %@", text, text)
        let done = XCTNSPredicateExpectation(predicate: shown, object: element)
        XCTAssertEqual(
            XCTWaiter.wait(for: [done], timeout: 5), .completed,
            "says \(element.value ?? "") \(element.label), not \(text)", line: line)
    }

    private func says(_ start: String, line: UInt = #line) {
        // Texts only: another element's value can be a number, which has no beginning.
        let found = window.staticTexts.matching(
            .words(start, atStart: true)
        ).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 5), "no “\(start)”", line: line)
    }

    private func picture(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    func testArrowsReadDaysAndReturnOpensOne() {
        open()
        focus()
        // Today is read before anything is chosen, after what is due today.
        expect(chart, startsWith: "Dec 26, 2026, Forecast. Balance, $9,924.31")
        key(.rightArrow)
        expect(chart, startsWith: "Dec 27, 2026")
        key(.home)
        expect(chart, startsWith: "Oct 1, 2026. Balance, $2,400.00")
        key(.leftArrow)
        expect(chart, startsWith: "Oct 1, 2026")
        key(.rightArrow, .shift)
        expect(chart, startsWith: "Oct 8, 2026")
        key(.end)
        expect(chart, startsWith: "Jan 25, 2027")
        key(.leftArrow)
        expect(chart, startsWith: "Jan 24, 2027")
        key(.return)
        expect(opened, startsWith: "Opened 2027-01-24")
    }

    func testOptionArrowsReadScheduledDaysAndACardStays() {
        open()
        focus()
        key(.rightArrow, .option)
        expect(chart, startsWith: "Dec 30, 2026, Forecast. Balance after, $9,864.31")
        key(.rightArrow, .option)
        expect(chart, startsWith: "Jan 1, 2027")
        key(.leftArrow, .option)
        expect(chart, startsWith: "Dec 30, 2026")
        key(.return)
        expect(opened, startsWith: "Opened 2026-12-30")
        picture("pic-pinned")
        // The pointer passes over other days, and the card stays.
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).hover()
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).hover()
        expect(chart, startsWith: "Dec 30, 2026")
        key(.escape)
        opened.hover()
        expect(chart, startsWith: "Dec 26, 2026")
    }

    func testThePointerReadsADayAndAClickOpensIt() {
        open()
        XCTAssertTrue(chart.waitForExistence(timeout: 10))
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).hover()
        expect(chart, startsWith: "Oct ")
        picture("pic-hover")
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).click()
        expect(opened, startsWith: "Opened 2026-10-")
        opened.hover()
        expect(chart, startsWith: "Dec 26, 2026")
    }

    func testRangesAreButtonsAndAContextMenu() {
        open()
        XCTAssertTrue(chart.waitForExistence(timeout: 10))
        expect(asked, startsWith: "Asked 3m 30")
        window.radioButtons["1M"].firstMatch.click()
        expect(asked, startsWith: "Asked 1m 30")
        window.radioButtons["90d"].firstMatch.click()
        expect(asked, startsWith: "Asked 1m 90")
        chart.rightClick()
        let all = gallery.menuItems["All time"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        XCTAssertTrue(gallery.menuItems["Next year"].firstMatch.exists)
        picture("pic-menu")
        all.click()
        expect(asked, startsWith: "Asked all 90")
        XCTAssertFalse(window.radioButtons["5Y"].exists, "a window the server does not offer")
    }

    func testBarsAreReadAndOpened() {
        open("Spending")
        focus()
        key(.home)
        expect(chart, startsWith: "Housing. Spending, $3,073.58")
        key(.downArrow)
        expect(chart, startsWith: "Travel")
        key(.return)
        expect(opened, startsWith: "Opened expenses.travel")
        key(.end)
        expect(chart, startsWith: "Everything else")
        key(.return)
        expect(opened, startsWith: "Opened expenses.travel")
    }

    func testAFailedForecastShowsTheHistory() {
        open("No Forecast")
        says("Could not load the forecast: ")
        XCTAssertTrue(chart.waitForExistence(timeout: 10))
        focus()
        key(.end)
        expect(chart, startsWith: "Dec 26, 2026. Balance")
        picture("pic-no-forecast")
    }

    func testOtherStates() {
        for sample in ["Minimum", "Card", "Brokerage"] {
            open(sample)
            XCTAssertTrue(chart.waitForExistence(timeout: 10))
            picture("pic-\(sample.lowercased())")
            gallery.terminate()
        }
        open("Empty")
        says("No balance history yet.")
    }

    private func capture(_ sample: String, as screen: String) {
        open(sample)
        XCTAssertTrue(chart.waitForExistence(timeout: 10))
        capture(screen)
    }

    func testCaptureBalance() { capture("Balance", as: "chart-balance") }
    func testCaptureNetWorth() { capture("Net Worth", as: "chart-net-worth") }
    func testCaptureSpending() { capture("Spending", as: "chart-spending") }
    func testCaptureBudget() { capture("Budget", as: "chart-budget") }
}
