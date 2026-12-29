import XCTest
import os

/// Drives the release app on the account of 50,000 transactions as a person would. The app marks how
/// long each step takes (`Timing`), this says which step it was, and `scripts/bench` reads both from
/// the machine's log and judges them: nothing is asserted here but that the steps were done.
///
/// A question about what a window shows makes the app describe every row of the ledger, which takes
/// minutes. So nothing is asked while the ledger is open whole.
final class LedgerPerformanceTests: ConnectUITestCase {
    private var release: XCUIApplication?
    override var app: XCUIApplication! { release }
    private var hand: Hand!
    private var places = Places()

    private static let account = "Everyday Checking"
    private static let steps = OSSignposter(
        subsystem: "io.github.mlamoure.Purser.UITests", category: "Performance")

    override func tearDown() async throws {
        release?.terminate()
        release = nil
        try await super.tearDown()
    }

    // MARK: Steps

    /// What the app marks from here on belongs to `name`.
    private func step(_ name: String, rest: Double = 0.6, _ work: () throws -> Void) rethrows {
        pause(rest)
        Self.steps.emitEvent("Step", "\(name, privacy: .public)")
        try work()
        pause(rest)
        Self.steps.emitEvent("Step", "-")
    }

    private func pause(_ seconds: Double) {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds))
    }

    private func start(restoring: Bool = false) {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ApplePersistenceIgnoreState", restoring ? "NO" : "YES",
            // As with a mouse, so that there is a scroller to drag.
            "-AppleShowScrollBars", "Always",
        ]
        release = app
        app.launch()
    }

    /// The window with the pages. Its title has the page's second line too.
    private var main: XCUIElement { app.windows["main"].firstMatch }

    /// A release build takes nothing from a test: the person signs in through the Connect window.
    private func signIn() throws {
        start()
        if window.waitForExistence(timeout: 5) {
            pair()
            openBrowser()
            try completeCopiedSignIn()
            XCTAssertTrue(main.waitForExistence(timeout: 30), "no page is open")
            XCUIApplication(bundleIdentifier: "com.apple.Safari").terminate()
            app.activate()
        }
        hand = Hand(app, main)
        let sidebar = main.outlines["sidebar"].cells
        let row = sidebar.matching(NSPredicate(format: "label BEGINSWITH %@", Self.account))
            .firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20), "the account is not in the sidebar")
        places.account = Self.center(row.frame)
        places.overview = Self.center(sidebar.firstMatch.frame)
    }

    /// Where things are on the screen.
    private struct Places {
        var account = CGPoint.zero
        var overview = CGPoint.zero
        var table = CGRect.zero
        var headers: [CGPoint] = []
        var middle: CGPoint { CGPoint(x: table.midX, y: table.midY) }
    }

    private static func center(_ frame: CGRect) -> CGPoint {
        CGPoint(x: frame.midX, y: frame.midY)
    }

    /// Opens the ledger and finds the places on it, in the view with next to no rows. A search would
    /// leave few rows too, but it puts a bar above the table, which moves everything down.
    private func openLedger() {
        hand.click(places.account)
        pause(3)
        for _ in 0..<2 { showNextView() }
        let table = NSPredicate(format: "identifier BEGINSWITH 'register.'")
        places.table = main.scrollViews.containing(table).firstMatch.frame
        let headers = main.outlines.matching(table).firstMatch.buttons
        places.headers = ["Payee", "Amount", "Date"].map {
            Self.center(headers[$0].firstMatch.frame)
        }
        XCTAssertGreaterThan(places.table.height, 100, "the table was not found")
        showNextView()
        toTheTop()
    }

    /// All Activity, Not Cleared, Upcoming, and around again.
    private func showNextView() {
        hand.press("]", [.command, .shift])
        pause(2)
    }

    /// The keyboard is in the search field.
    private func clearSearch() {
        hand.press("a", .command)
        hand.press(.delete)
        pause(3)
    }

    /// Also gives the keyboard back to the table.
    private func toTheTop() {
        hand.click(places.middle)
        hand.press(.home)
        pause(1.5)
    }

    // MARK: The ledger

    /// Every interaction on one account, in one window and then in three. The names are the ones
    /// `scripts/lib/bench.py` judges.
    func testLedger() throws {
        try signIn()
        // The first time, fonts and views are made; a person waits for that too.
        step("open account", rest: 2) {
            for _ in 0..<5 {
                hand.click(places.account)
                pause(1.5)
                hand.click(places.overview)
                pause(1)
            }
        }
        openLedger()
        step("click") {
            for row in 0..<6 {
                hand.click(CGPoint(x: places.middle.x, y: places.middle.y + 24 * CGFloat(row)))
            }
        }
        step("arrow") { hand.press(.downArrow, times: 40) }
        step("type") {
            for name in ["con", "fab", "adv", "con", "fab"] {
                hand.type(name)
                pause(1.2)
            }
        }
        step("page down") { hand.press(.pageDown, times: 30) }
        hand.press(.home)
        pause(1)
        hand.type("zzz")
        pause(1.5)
        step("split", rest: 1) {
            for _ in 0..<4 {
                hand.press(.rightArrow)
                pause(0.5)
                hand.press(.leftArrow)
                pause(0.5)
            }
        }
        try scroll()
        ask()

        for _ in 0..<2 {
            hand.press("n", [.command, .option])
            pause(3)
        }
        step("windows") { hand.scroll(places.middle, by: 900, times: 15) }
    }

    private func scroll() throws {
        step("wheel") { hand.scroll(places.middle, by: 900, times: 25) }
        toTheTop()
        step("scroller", rest: 1.5) { dragScroller(speed: 200) }
        hand.click(places.middle)
        step("keys", rest: 1) { hand.press(.pageUp, times: 120) }
        // Once before, so that both ends are read.
        hand.press(.home)
        pause(1.5)
        hand.press(.end)
        pause(1.5)
        hand.press(.home)
        pause(1.5)
        step("end", rest: 1.5) {
            for _ in 0..<4 {
                hand.press(.end)
                hand.press(.home)
            }
        }
        try live("live")
        toTheTop()
    }

    /// An agent's changes arrive while the table moves.
    private func live(_ name: String) throws {
        try step(name, rest: 1.5) {
            for _ in 0..<5 {
                try control(.agentWrite())
                hand.scroll(places.middle, by: 900, times: 5)
            }
        }
    }

    /// The scroller from the top to the bottom. Only the first drag of a test is one: a second moves
    /// nothing, whatever it is that XCTest sends.
    private func dragScroller(speed: CGFloat) {
        // Nearer to the window's edge, a press takes hold of the window.
        let x = places.table.maxX - 11
        // The middle of the scroller at both ends, below the header.
        let (top, bottom) = (places.table.minY + 40, places.table.maxY - 12)
        hand.drag(from: CGPoint(x: x, y: top), to: CGPoint(x: x, y: bottom), speed: speed)
    }

    /// What the server is asked again for: each waits for an answer.
    private func ask() {
        step("sort", rest: 2) {
            for header in places.headers + [places.headers[2]] {
                hand.click(header)
                pause(2)
            }
        }
        step("filter", rest: 2) {
            for _ in 0..<6 { showNextView() }
        }
        hand.click(places.middle)
        selectAll("select all")
        hand.press("f", .command)
        pause(1.5)
        step("search", rest: 2) {
            for name in ["contoso", "fabrikam", "adventure"] {
                hand.press("a", .command)
                hand.type(name)
                pause(2)
            }
        }
        clearSearch()
    }

    private func selectAll(_ name: String) {
        for _ in 0..<3 {
            step(name, rest: 1.5) { hand.press("a", .command) }
            // Outside the step: on a row that is selected among others the system waits for a second
            // click before it lets go of them. A key would have the app describe every selected row.
            hand.clickOnScreen(places.middle)
            pause(1.5)
        }
    }

    // MARK: Launch and memory

    /// Launches as after a quit, on the ledger. The app waits for the server only after its window
    /// is there, so the metric has no server time in it.
    func testLaunch() throws {
        try signIn()
        hand.click(places.account)
        pause(4)
        hand.press("q", .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))
        let options = XCTMeasureOptions()
        options.iterationCount = 5
        measure(metrics: [XCTApplicationLaunchMetric(waitUntilResponsive: true)], options: options)
        {
            start(restoring: true)
        }
    }

    /// The whole ledger twice, by wheel and slowly enough that each page is read. The metric makes
    /// a first pass that it does not count, which reads the rows, so what it says is what the second added.
    func testMemoryAndEveryRowRead() throws {
        try signIn()
        openLedger()
        func pass() {
            // Two pages of 200 rows at a time: the table reads the ones around the page it shows
            // too. A few more than there are, for rows with a second line.
            step("whole", rest: 1) { hand.scroll(places.middle, by: 400 * 24, times: 140) }
            toTheTop()
        }
        let options = XCTMeasureOptions()
        options.iterationCount = 1
        measure(metrics: [XCTMemoryMetric(application: app)], options: options) { pass() }
        // Every row is there now, which is the most the app ever has to go through.
        try live("live all")
        toTheTop()
        selectAll("select every")
    }
}
