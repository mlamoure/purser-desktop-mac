import XCTest

/// The toolbar in the arrangement a person gives it.
final class ToolbarTests: WindowsUITestCase {
    private static let arrangement = "NSToolbar Configuration main"

    /// What an earlier version of the app saved, which had no Filter and no Ask item.
    private func old(_ items: String) -> [String] {
        let usual = "history, NSToolbarFlexibleSpaceItem, views, commands, options, search, agent"
        func list(_ items: String) -> String {
            "(NSToolbarToggleSidebarItem, NSToolbarSidebarTrackingSeparatorItemIdentifier, "
                + items + ")"
        }
        return [
            "-" + Self.arrangement,
            """
            {"TB Display Mode" = 2; "TB Is Shown" = 1; "TB Size Mode" = 1; \
            "TB Default Item Identifiers" = \(list(usual)); "TB Item Identifiers" = \(list(items));}
            """,
        ]
    }

    /// The arrangement is the one thing kept in the app's real preferences. Bringing an old one
    /// with the usual order up to date leaves the usual toolbar for the next test.
    override func tearDown() async throws {
        if app != nil { putBack() }
        try await super.tearDown()
    }

    /// So wide that every item has room.
    private func openWide(_ page: String) {
        open(page)
        resize(app.windows.firstMatch, to: CGSize(width: 1330, height: 740))
    }

    private func putBack() {
        leaveNoWindow()
        launchArguments = old(
            "history, NSToolbarFlexibleSpaceItem, views, commands, options, search, agent")
        openWide("bills")
        XCTAssertTrue(ask.waitForExistence(timeout: 5))
    }

    private var toolbar: XCUIElement { app.windows.firstMatch.toolbars.firstMatch }
    private var ask: XCUIElement { toolbar.buttons["Ask"].firstMatch }

    /// Takes an item out: a drag with Command, as in any Mac app.
    private func remove(_ item: XCUIElement) {
        XCUIElement.perform(withKeyModifiers: .command) {
            let place = item.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            place.click(
                forDuration: 0.4, thenDragTo: place.withOffset(CGVector(dx: -60, dy: 330)))
        }
        XCTAssertTrue(item.waitForNonExistence(timeout: 5), "it was taken out")
    }

    private func show(_ mode: String) {
        toolbar.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5)).rightClick()
        let item = app.menuItems[mode].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), mode)
        item.click()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
    }

    func testAnArrangementOutlivesPagesAndAQuit() {
        openWide("bills")
        expect(front: "Bills & income")
        XCTAssertTrue(ask.waitForExistence(timeout: 5))
        remove(ask)
        for (key, page) in [("3", "Transactions"), ("6", "Budgets"), ("1", "Overview")] {
            app.typeKey(key, modifierFlags: .command)
            expect(front: page)
            XCTAssertFalse(ask.exists, page)
            XCTAssertTrue(toolbar.buttons["Agent"].exists, page)
        }
        app.typeKey("n", modifierFlags: [.command, .option])
        waitForWindows(2)
        XCTAssertFalse(ask.exists, "in every window")
        quit()
        reopen()
        expect(front: "Overview")
        XCTAssertFalse(ask.exists, "after a quit")
        app.typeKey("5", modifierFlags: .command)
        expect(front: "Bills & income")
        XCTAssertTrue(toolbar.radioGroups["toolbar.views"].exists || toolbar.buttons.count > 3)
    }

    func testAnUpdateThatAddsAnItemKeepsTheArrangement() {
        launchArguments = old(
            "history, NSToolbarFlexibleSpaceItem, agent, views, commands, options, search")
        openWide("transactions")
        expect(front: "Transactions")
        XCTAssertTrue(ask.waitForExistence(timeout: 5), "the new item is there")
        let filter = toolbar.buttons["Filter"].firstMatch
        XCTAssertTrue(filter.exists, "and the other one")
        XCTAssertLessThan(
            toolbar.buttons["Agent"].firstMatch.frame.minX, filter.frame.minX,
            "the person's order stays")
        attach("after an update")
    }

    func testEveryWayToShowIt() {
        openWide("bills")
        expect(front: "Bills & income")
        for mode in ["Icon and Text", "Text Only", "Icon Only"] {
            show(mode)
            attach(mode)
            // As text it is a command, and says so.
            let names =
                mode == "Text Only"
                ? ["Back", "Forward", "Ask About Selection…", "Show Agent"] : ["Ask", "Agent"]
            for name in names {
                XCTAssertTrue(
                    toolbar.descendants(matching: .any)[name].firstMatch.exists,
                    "\(name), \(mode): \(toolbar.debugDescription.prefix(1800))")
            }
            if mode == "Text Only" {
                app.typeKey("3", modifierFlags: .command)
                expect(front: "Transactions")
                let filter = toolbar.descendants(matching: .any).matching(
                    NSPredicate(format: "title == 'Filter…' OR label == 'Filter…'")
                ).firstMatch
                XCTAssertTrue(filter.waitForExistence(timeout: 5), toolbar.debugDescription)
                filter.click()
                XCTAssertTrue(
                    app.popovers.buttons["Clear Filters"].firstMatch.waitForExistence(timeout: 5))
                attach("filters from a toolbar of words")
                app.typeKey(.escape, modifierFlags: [])
                app.typeKey("5", modifierFlags: .command)
                expect(front: "Bills & income")
            }
        }
    }

    func testWhatHasNoRoomIsInTheOverflowMenu() {
        openWide("transactions")
        expect(front: "Transactions")
        show("Icon and Text")
        resize(app.windows.firstMatch, to: .zero)
        attach("minimum, icon and text")
        let more = toolbar.popUpButtons["more toolbar items"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.click()
        XCTAssertTrue(more.menuItems["Ask About Selection…"].waitForExistence(timeout: 5))
        XCTAssertTrue(more.menuItems["Show Agent"].exists)
        attach("the overflow menu")
        let filter = more.menuItems["Filter…"].firstMatch
        XCTAssertTrue(filter.exists, more.debugDescription)
        filter.click()
        XCTAssertTrue(
            app.popovers.buttons["Clear Filters"].firstMatch.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        choose("View", "Filter…")
        XCTAssertTrue(
            app.popovers.buttons["Clear Filters"].firstMatch.waitForExistence(timeout: 5))
        attach("minimum, filters")
        app.typeKey(.escape, modifierFlags: [])
    }

    /// At the smallest size, with the sidebar open, what has no room does in the menu what it does in
    /// the toolbar: a switch and a filter are submenus.
    func testTheOverflowMenuDoesWhatItsItemsDo() {
        open("investments", scene: "investments-tax")
        expect(front: "Investments")
        resize(app.windows.firstMatch, to: .zero)
        let more = toolbar.popUpButtons["more toolbar items"].firstMatch
        func choose(_ title: String, in item: String) {
            XCTAssertTrue(more.waitForExistence(timeout: 5), toolbar.debugDescription)
            more.click()
            let form = more.menuItems[item].firstMatch
            XCTAssertTrue(form.waitForExistence(timeout: 5), more.debugDescription)
            form.hover()
            let choice = form.menuItems[title].firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout: 5), more.debugDescription)
            attach("the overflow menu, \(item)")
            XCTAssertTrue(choice.isEnabled, title)
            choice.click()
        }
        let window = app.windows.firstMatch
        choose("Retirement Accounts", in: "Filter")
        wait("the retirement accounts") { window.title.contains("Investments") && more.isHittable }
        attach("the retirement accounts")
        choose("Allocation", in: "View")
        XCTAssertTrue(
            window.descendants(matching: .any)["allocation.bar.Asset mix"].firstMatch
                .waitForExistence(timeout: 10))
        choose("Tax", in: "View")
        // Retirement accounts have no tax years.
        choose("All Accounts", in: "Filter")
        // The year is a choice of this view, beside the accounts.
        choose("2025", in: "Filter")
        XCTAssertTrue(
            window.staticTexts.matching(
                NSPredicate(
                    format: "value CONTAINS 'Sold in 2025' OR label CONTAINS 'Sold in 2025'")
            ).firstMatch.waitForExistence(timeout: 10))
        attach("the tax view of 2025")
    }
}
