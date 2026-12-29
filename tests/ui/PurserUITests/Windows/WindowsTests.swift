import XCTest

/// Several windows and tabs, and what comes back of them after a quit, whatever the Mac is set to
/// and wherever the server is.
final class WindowsTests: WindowsUITestCase {
    private var window: XCUIElement { app.windows.firstMatch }

    private func frames() -> [String: CGRect] {
        Dictionary(
            app.windows.allElementsBoundByIndex.map { ($0.title, $0.frame) },
            uniquingKeysWith: { first, _ in first })
    }

    private func newWindow(_ count: Int) {
        app.typeKey("n", modifierFlags: [.command, .option])
        waitForWindows(count)
    }

    private func newTab(_ count: Int) {
        app.typeKey("t", modifierFlags: .command)
        wait("a tab") { window.tabs.count == count }
    }

    private func move(_ window: XCUIElement, by distance: CGVector) {
        let title = window.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0))
            .withOffset(CGVector(dx: 0, dy: 6))
        title.click(forDuration: 0.3, thenDragTo: title.withOffset(distance))
    }

    func testThreeWindowsTwoOfThemTabsComeBackInTheirPlaces() {
        open("bills")
        expect(front: "Bills & income")
        resize(window, to: CGSize(width: 1000, height: 600))
        move(window, by: CGVector(dx: -200, dy: -60))
        newWindow(2)
        app.typeKey("6", modifierFlags: .command)
        expect(front: "Budgets")
        resize(window, to: CGSize(width: 1120, height: 660))
        move(window, by: CGVector(dx: 260, dy: 160))
        newTab(2)
        app.typeKey("8", modifierFlags: .command)
        expect(front: "Accounts")
        let before = frames()
        XCTAssertEqual(before.count, 2)
        quit()

        reopen()
        waitForWindows(2)
        expect(front: "Accounts")
        wait("each is in its place") { frames() == before }
        XCTAssertEqual(frames(), before)
        XCTAssertEqual(window.tabs.count, 2)
        // A tab is named after its page.
        let tabs = window.tabs.allElementsBoundByIndex.map { $0.title + $0.label }
        XCTAssertTrue(tabs[0].hasPrefix("Budgets") && tabs[1].hasPrefix("Accounts"), "\(tabs)")
        choose("Window", "Show Previous Tab")
        expect(front: "Budgets")
    }

    func testTabsMoveBetweenWindows() {
        open("bills")
        expect(front: "Bills & income")
        newTab(2)
        app.typeKey("6", modifierFlags: .command)
        expect(front: "Budgets")
        choose("Window", "Move Tab to New Window")
        waitForWindows(2)
        expect(front: "Budgets")
        // Each has its own page, and its own way back.
        XCTAssertTrue(window.toolbars.buttons["Back"].isEnabled)
        choose("Window", "Merge All Windows")
        waitForWindows(1)
        wait("both as tabs") { window.tabs.count == 2 }
    }

    func testTheDockOpensAWindowWhenNoneIs() {
        open("bills")
        expect(front: "Bills & income")
        app.typeKey("w", modifierFlags: .command)
        waitForWindows(0)
        XCTAssertEqual(app.state, .runningForeground, "it goes on without a window")
        let dock = XCUIApplication(bundleIdentifier: "com.apple.dock")
        let icon = dock.descendants(matching: .any).matching(
            NSPredicate(format: "title == 'Purser' OR label == 'Purser'")
        ).firstMatch
        XCTAssertTrue(icon.waitForExistence(timeout: 5), dock.debugDescription)
        // The Dock may be hidden until the pointer is at the edge.
        let edge = (NSScreen.screens.first?.frame.height ?? 0) - 1
        icon.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: 20, dy: edge - icon.frame.minY)).hover()
        wait("the Dock") { icon.isHittable }
        icon.click()
        waitForWindows(1)
        expect(front: "Overview")
    }

    func testAChangeInOneWindowIsInTheOther() {
        open("account:Checking")
        expect(front: "Checking")
        XCTAssertTrue(list.cells.firstMatch.waitForExistence(timeout: 10))
        newWindow(2)
        expect(front: "Checking")
        let other = app.windows.element(boundBy: 1)
        func names(_ window: XCUIElement) -> [String] {
            window.outlines["sidebar"].cells.allElementsBoundByIndex.map(\.label)
        }
        let before = names(other)
        choose("Account", "Rename…")
        let field = window.sheets.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText("Daily Money\r")
        wait("the front window has it") {
            names(window).contains { $0.hasPrefix("Daily Money") }
        }
        wait("so has the other") {
            names(app.windows.element(boundBy: 1)).contains { $0.hasPrefix("Daily Money") }
        }
        XCTAssertNotEqual(names(app.windows.element(boundBy: 1)), before)
    }

    func testFullScreenComesBack() {
        open("budgets")
        expect(front: "Budgets")
        resize(window, to: CGSize(width: 1100, height: 640))
        let small = window.frame
        app.typeKey("f", modifierFlags: [.command, .control])
        wait("full screen") { window.frame.width >= 1900 }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 2))
        quit()
        reopen()
        expect(front: "Budgets")
        wait("full screen again") { window.frame.width >= 1900 }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 2))
        app.typeKey("f", modifierFlags: [.command, .control])
        wait("its size from before") { window.frame.size == small.size }
    }

    // MARK: Settings

    func testSettingsComesBackWithItsPane() {
        open("overview", .signedIn)
        expect(front: "Overview")
        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows.matching(identifier: "settings").firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        app.toolbars.buttons["Rules"].click()
        XCTAssertTrue(app.windows["Rules"].waitForExistence(timeout: 5))
        move(settings, by: CGVector(dx: 140, dy: 70))
        let place = settings.frame.origin
        quit()

        reopen()
        XCTAssertTrue(app.windows["Rules"].waitForExistence(timeout: 20))
        wait("its place") { settings.frame.origin == place }
        XCTAssertEqual(app.windows.count, 2)
        // Closed, it stays closed.
        app.windows["Rules"].buttons[XCUIIdentifierCloseWindow].click()
        XCTAssertTrue(settings.waitForNonExistence(timeout: 5))
        quit()
        reopen()
        expect(front: "Overview")
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 2))
        XCTAssertFalse(settings.exists)
    }

    // MARK: Whatever the Mac is set to

    /// "Close windows when quitting an application", in System Settings.
    private func systemKeepsWindows(_ keeps: Bool?) {
        CFPreferencesSetValue(
            "NSQuitAlwaysKeepsWindows" as CFString, keeps.map { $0 as CFBoolean },
            kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(
            kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }

    func testWindowsComeBackWithTheSystemSettingOnAndOff() {
        defer { systemKeepsWindows(nil) }
        for keeps in [false, true] {
            systemKeepsWindows(keeps)
            open(keeps ? "budgets" : "bills")
            expect(front: keeps ? "Budgets" : "Bills & income")
            quit()
            reopen()
            expect(front: keeps ? "Budgets" : "Bills & income")
            leaveNoWindow()
        }
    }

    // MARK: Wherever the server is

    func testAServerThatIsAwayLeavesTheWindowAndSaysSo() {
        open("budgets", .signedIn)
        expect(front: "Budgets")
        resize(window, to: CGSize(width: 1080, height: 640))
        let frame = window.frame
        quit()
        let away = suite.link.replacingOccurrences(of: ":8443", with: ":9")
        reopen(environment: ["PURSER_TEST_LINK": away])
        expect(front: "Budgets")
        wait("its place") { window.frame == frame }
        let words = window.staticTexts.matching(
            NSPredicate(
                format:
                    "value CONTAINS 'did not answer' OR label CONTAINS 'did not answer'"
            ))
        XCTAssertTrue(words.firstMatch.waitForExistence(timeout: 30))
        attach("server away")
    }

    func testSignedOutTheConnectWindowComesFirst() throws {
        open("budgets", .signedIn)
        expect(front: "Budgets")
        quit()
        restoresWindows = true
        launch(.connect)
        XCTAssertTrue(app.windows["Connect to Purser"].waitForExistence(timeout: 20))
        waitForWindows(1)
    }

    func testSigningOutLeavesNothingOfWhatWasLookedAt() throws {
        open("budgets", .signedIn)
        expect(front: "Budgets")
        choose("Purser", "Sign Out")
        let confirm = app.sheets.buttons["Sign Out"].firstMatch
        if confirm.waitForExistence(timeout: 5) { confirm.click() }
        XCTAssertTrue(app.windows["Connect to Purser"].waitForExistence(timeout: 20))
        waitForWindows(1)
        quit()
        reopen()
        expect(front: "Overview")
        XCTAssertFalse(window(of: "Budgets").exists)
        XCTAssertFalse(window.toolbars.buttons["Back"].isEnabled)
    }

    func testASignInThatEndedLeavesTheWindowsForTheNext() throws {
        open("budgets", .signedIn)
        expect(front: "Budgets")
        XCTAssertTrue(
            window.outlines["sidebar"].cells.element(boundBy: 9)
                .waitForExistence(timeout: 15))
        try revokeDevice()
        XCTAssertTrue(app.windows["Connect to Purser"].waitForExistence(timeout: 30))
        waitForWindows(1)
        quit()
        reopen()
        expect(front: "Budgets")
    }
}
