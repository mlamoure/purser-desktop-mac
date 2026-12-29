import XCTest

/// The app's frame: pages by the keyboard, the way back, several windows and tabs, what comes back
/// after a quit and after signing out, and the names VoiceOver says.
final class ShellTests: PurserUITestCase {
    private let pages = [
        "Overview", "Needs attention", "Transactions", "Spending", "Bills & income", "Budgets",
        "Investments", "Accounts",
    ]

    func testEveryPageOpensByItsShortcut() {
        launch(.synthetic)
        for (index, page) in pages.enumerated().reversed() {
            app.typeKey("\(index + 1)", modifierFlags: .command)
            expect(front: page)
            XCTAssertTrue(row(page).isSelected, "\(page) is selected in the sidebar")
        }
        app.typeKey(.downArrow, modifierFlags: [.command, .option])
        expect(front: "Savings")
        XCTAssertTrue(row("Favorite, Savings").isSelected)
    }

    func testBackAndForward() {
        launch(.synthetic, page: "overview")
        expect(front: "Overview")
        let back = app.windows.firstMatch.toolbars.buttons["Back"]
        XCTAssertFalse(back.isEnabled)
        click(row("Spending"))
        expect(front: "Spending")
        click(row("Favorite, Savings"))
        expect(front: "Savings")
        app.typeKey("[", modifierFlags: .command)
        expect(front: "Spending")
        back.click()
        expect(front: "Overview")
        app.typeKey("]", modifierFlags: .command)
        expect(front: "Spending")
        app.windows.firstMatch.toolbars.buttons["Forward"].click()
        expect(front: "Savings")
        XCTAssertFalse(app.windows.firstMatch.toolbars.buttons["Forward"].isEnabled)
    }

    func testTwoWindowsAndTabs() {
        launch(.synthetic, page: "bills")
        expect(front: "Bills & income")
        app.typeKey("n", modifierFlags: [.command, .option])
        waitForWindows(2)
        app.typeKey("6", modifierFlags: .command)
        expect(front: "Budgets")
        XCTAssertTrue(app.windows["Bills & income"].exists, "the other window stays where it was")

        app.typeKey("t", modifierFlags: .command)
        let tabs = app.windows.firstMatch.tabs
        XCTAssertTrue(tabs.element(boundBy: 1).waitForExistence(timeout: 5))
        XCTAssertEqual(tabs.count, 2)
        app.typeKey("4", modifierFlags: .command)
        expect(front: "Spending")
        app.menuBars.menuBarItems["Window"].click()
        app.menuBars.menuItems["Show Previous Tab"].click()
        expect(front: "Budgets")

        app.typeKey("w", modifierFlags: .command)
        app.typeKey("w", modifierFlags: .command)
        app.typeKey("w", modifierFlags: .command)
        waitForWindows(0)
        XCTAssertEqual(app.state, .runningForeground)
        // With no window open, a page opens one.
        app.typeKey("7", modifierFlags: .command)
        expect(front: "Investments")
    }

    func testWindowsComeBackAfterAQuit() {
        restoresWindows = true
        launch(.synthetic)
        // Whatever an earlier run left.
        while app.windows.count > 0 { app.typeKey("w", modifierFlags: .command) }
        app.typeKey("4", modifierFlags: .command)
        expect(front: "Spending")
        app.typeKey("6", modifierFlags: .command)
        expect(front: "Budgets")
        app.typeKey("n", modifierFlags: [.command, .option])
        waitForWindows(2)
        app.typeKey("5", modifierFlags: .command)
        expect(front: "Bills & income")
        click(app.windows.firstMatch.outlines["sidebar"].disclosureTriangles.firstMatch)
        XCTAssertTrue(row("Favorite, Savings").waitForNonExistence(timeout: 5))
        app.typeKey("t", modifierFlags: .command)
        XCTAssertTrue(
            app.windows.firstMatch.tabs.element(boundBy: 1).waitForExistence(timeout: 5))
        app.typeKey("7", modifierFlags: .command)
        expect(front: "Investments")
        let frame = app.windows.firstMatch.frame
        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))

        launch(.synthetic)
        expect(front: "Investments")
        waitForWindows(2)
        XCTAssertEqual(app.windows.firstMatch.frame, frame)
        XCTAssertEqual(app.windows.firstMatch.tabs.count, 2)
        XCTAssertTrue(row("Banking").waitForExistence(timeout: 5))
        XCTAssertFalse(row("Favorite, Savings").exists, "the group is still folded")
        // Its name goes on with the page's subtitle.
        let budgets = NSPredicate(format: "title BEGINSWITH 'Budgets'")
        let other = app.windows.matching(budgets).firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 5))
        // And its way back is there.
        app.menuBars.menuBarItems["Window"].click()
        app.menuBars.menuBarItems["Window"].menuItems.matching(budgets).firstMatch.click()
        expect(front: "Budgets")
        app.typeKey("[", modifierFlags: .command)
        expect(front: "Spending")
    }

    func testTheWindowHasAMinimumSizeAndItsPanesGiveWay() {
        launch(.synthetic)
        expect(front: "Overview")
        let window = app.windows.firstMatch
        app.typeKey("a", modifierFlags: [.command, .option])
        let agent = window.descendants(matching: .any)["agent.heading"].firstMatch
        XCTAssertTrue(agent.waitForExistence(timeout: 5))
        resize(window, to: .zero)
        XCTAssertEqual(window.frame.size, CGSize(width: 900, height: 560))
        XCTAssertTrue(agent.waitForNonExistence(timeout: 5), "the agent's pane gives way first")
        XCTAssertTrue(window.frame.contains(row("Spending").frame), "the sidebar stays")

        // Asked for in a short window, it takes the sidebar's place.
        app.typeKey("a", modifierFlags: [.command, .option])
        XCTAssertTrue(agent.waitForExistence(timeout: 5))
        XCTAssertTrue(row("Spending").waitForNonExistence(timeout: 5))
        XCTAssertEqual(window.frame.size, CGSize(width: 900, height: 560))
        app.typeKey("s", modifierFlags: [.command, .control])
        XCTAssertTrue(row("Spending").waitForExistence(timeout: 5))
        XCTAssertTrue(agent.waitForNonExistence(timeout: 5))
        XCTAssertEqual(window.frame.size, CGSize(width: 900, height: 560))

        // With just enough room for both, the window still keeps its size.
        resize(window, to: CGSize(width: 1100, height: 600))
        let size = window.frame.size
        app.typeKey("a", modifierFlags: [.command, .option])
        XCTAssertTrue(agent.waitForExistence(timeout: 5))
        XCTAssertTrue(row("Spending").exists)
        XCTAssertEqual(window.frame.size, size)
    }

    func testSettingsOpensAPanePerSection() {
        launch(.synthetic)
        expect(front: "Overview")
        app.typeKey(",", modifierFlags: .command)
        // It opens at the pane it was left at, which may be another test's.
        let settings = app.windows.matching(identifier: "settings").firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        app.toolbars.buttons["General"].click()
        XCTAssertTrue(app.windows["General"].waitForExistence(timeout: 5))
        for pane in [
            "Overview", "Connections", "Categories", "Rules", "Market Data", "Agents & API",
            "Devices", "Users", "Security",
        ] {
            app.toolbars.buttons[pane].click()
            XCTAssertTrue(app.windows[pane].waitForExistence(timeout: 5), pane)
        }
        app.typeKey("w", modifierFlags: .command)
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(app.windows["Security"].waitForExistence(timeout: 5), "the last pane")
    }

    func testAnInertCopySaysSoInEveryWindowAndOffersNoSync() {
        launch(.synthetic, scene: "inert")
        expect(front: "Overview")
        let words = "This copy is inert: no bank syncs and no outbound calls"
        XCTAssertTrue(banner(app.windows.firstMatch, words).waitForExistence(timeout: 10))
        app.menuBars.menuBarItems["Account"].click()
        XCTAssertFalse(app.menuBars.menuItems["Sync All Accounts"].isEnabled)
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows.matching(identifier: "settings").firstMatch
        XCTAssertTrue(banner(settings, words).waitForExistence(timeout: 5))
    }

    func testAboutAndCopyLogs() throws {
        // Another test may have left its own copy there.
        NSPasteboard.general.clearContents()
        launch(.signedIn)
        expect(front: "Overview")
        app.menuBars.menuBarItems["Purser"].click()
        app.menuBars.menuItems["About Purser"].click()
        let about = app.windows["About Purser"]
        XCTAssertTrue(about.links["PolyForm Noncommercial 1.0.0"].waitForExistence(timeout: 5))
        app.typeKey("w", modifierFlags: .command)

        app.menuBars.menuBarItems["Help"].click()
        app.menuBars.menuItems["Copy Logs"].click()
        var logs = ""
        wait("the logs are copied") {
            logs = NSPasteboard.general.string(forType: .string) ?? ""
            return logs.hasPrefix("Purser for Mac ")
        }
        XCTAssertFalse(logs.contains("purser_rt_"), "a credential was copied")
        XCTAssertFalse(logs.contains("Server: not connected"))
    }

    func testARevokedDeviceClosesTheWindowsAndShowsConnect() throws {
        launch(.signedIn, page: "budgets")
        expect(front: "Budgets")
        XCTAssertTrue(row("Overview").waitForExistence(timeout: 10))
        app.typeKey("n", modifierFlags: [.command, .option])
        waitForWindows(2)
        try revokeDevice()
        XCTAssertTrue(app.windows["Connect to Purser"].waitForExistence(timeout: 30))
        waitForWindows(1)
        XCTAssertFalse(app.windows["Budgets"].exists)
    }

    func testEveryRowAndToolbarItemHasAName() throws {
        launch(.signedIn)
        expect(front: "Overview")
        let rows = app.outlines["sidebar"].cells
        XCTAssertTrue(row("Banking").waitForExistence(timeout: 15))
        for index in 0..<rows.count {
            XCTAssertFalse(rows.element(boundBy: index).label.isEmpty, "row \(index)")
        }
        for name in ["Back", "Forward", "Ask", "Agent"] {
            XCTAssertTrue(app.toolbars.buttons[name].exists, name)
        }
        XCTAssertTrue(app.toolbars.searchFields["Search"].exists)
        for button in app.toolbars.buttons.allElementsBoundByIndex {
            XCTAssertFalse(button.label.isEmpty, button.debugDescription)
        }
        // Away from the toolbar, whose tooltips are the system's.
        app.windows.firstMatch.staticTexts["Net worth"].hover()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 2))
        // What Accessibility Inspector would find. Contrast is the system's own colours.
        try auditNames()

        // A heading there has no bank and no last sync. Its row is one sentence all the same.
        app.typeKey("8", modifierFlags: .command)
        expect(front: "Accounts")
        let list = app.outlines["Accounts"]
        XCTAssertTrue(list.cells.firstMatch.waitForExistence(timeout: 10))
        let cells = list.cells.allElementsBoundByIndex
        XCTAssertTrue(cells.contains { $0.label.isEmpty }, "no cell is empty")
        let heading = list.cells.matching(NSPredicate(format: "label BEGINSWITH 'Banking, '"))
        XCTAssertEqual(heading.count, 1, "one cell speaks for the row")
        try auditNames()
    }

    func testCapture() {
        launch(.signedIn)
        expect(front: "Overview")
        XCTAssertTrue(row("Banking").waitForExistence(timeout: 15))
        capture("shell")
    }

    /// The toolbar of macOS 26 stayed light under the banner.
    func testTheToolbarTurnsDarkOverTheBanner() {
        launch(.synthetic, scene: "inert")
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 15))
        setAppearance(.light, of: window)
        defer { XCUIDevice.shared.appearance = .light }
        setAppearance(.dark, of: window)
        let search = window.toolbars.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        let end = Date(timeIntervalSinceNow: 8)
        while brightness(of: search) > 0.5, Date() < end {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.5))
        }
        capture("dark, with the banner")
        XCTAssertLessThan(brightness(of: search), 0.5)
    }

    func testInertCapture() {
        launch(.synthetic, scene: "inert")
        expect(front: "Overview")
        XCTAssertTrue(row("Banking").waitForExistence(timeout: 15))
        capture("inert")
    }

    // MARK: Helpers

    private func banner(_ window: XCUIElement, _ words: String) -> XCUIElement {
        window.staticTexts.matching(NSPredicate(format: "value == %@", words)).firstMatch
    }

    /// XCTest calls everything in the sidebar's list not hittable, though a click reaches it. A
    /// click at its place is the same click.
    private func click(_ element: XCUIElement) {
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
    }

    /// A row by the start of what VoiceOver says for it: "Savings, $737.50".
    private func row(_ name: String) -> XCUIElement {
        app.windows.firstMatch.outlines["sidebar"].cells.matching(
            NSPredicate(format: "label == %@ OR label BEGINSWITH %@", name, name + ", ")
        ).firstMatch
    }

    private func expect(
        front title: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        wait("\(title) is in front", file: file, line: line) {
            app.windows.count > 0 && isInFront(title)
        }
    }

    private func waitForWindows(
        _ count: Int, file: StaticString = #filePath, line: UInt = #line
    ) {
        wait("\(count) windows", file: file, line: line) { app.windows.count == count }
    }

    private func wait(
        _ what: String, file: StaticString = #filePath, line: UInt = #line,
        until isTrue: () -> Bool
    ) {
        let end = Date(timeIntervalSinceNow: 10)
        while !isTrue() {
            if Date() > end {
                let titles = app.windows.allElementsBoundByIndex.map(\.title)
                return XCTFail("not in time: \(what); windows: \(titles)", file: file, line: line)
            }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        }
    }
}
