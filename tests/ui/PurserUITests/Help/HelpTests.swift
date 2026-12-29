import AppKit
import XCTest

final class HelpTests: HelpUITestCase {
    /// Every title of `HelpTopic`, which these tests cannot see.
    private let topics = [
        "Connect to your server", "Work in the register", "Split a transaction",
        "Matches and transfers", "Bills and income", "Budgets", "Investments",
        "Import transactions", "Export and print", "Work with your agent", "Use the keyboard",
        "If something goes wrong",
    ]

    func testHelpOpensAndListsEveryTopic() {
        launch(.synthetic)
        choose("Help", "Purser Help")
        XCTAssertTrue(viewer.webViews["Purser Help"].waitForExistence(timeout: 30))
        for topic in topics {
            XCTAssertTrue(
                viewer.webViews.links[topic].waitForExistence(timeout: 10),
                "\(topic) is not listed")
        }
    }

    /// The search field at the top of the Help menu, which needs neither the viewer nor a network.
    func testTheHelpMenusSearchFindsEveryTopic() {
        launch(.synthetic)
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10))
        let help = app.menuBars.menuBarItems["Help"]
        for topic in topics {
            // macOS reads a new book's index at the first search, and does not add to that answer.
            // That takes a minute in a machine that just started.
            wait("the Help menu finds \(topic)", for: topic == topics.first ? 180 : 20) {
                help.click()
                app.typeText(topic)
                defer {
                    app.typeKey(.escape, modifierFlags: [])
                    app.typeKey(.escape, modifierFlags: [])
                }
                return isTopic(topic, in: help.tables.firstMatch)
            }
        }
    }

    /// Whether the menu lists the topic. A command can have its name: macOS 27 has a question mark
    /// at a topic only, and macOS 26 has the topics last, under a heading when there are commands.
    private func isTopic(_ topic: String, in results: XCUIElement) -> Bool {
        let found = results.staticTexts.matching(identifier: topic)
        guard found.firstMatch.waitForExistence(timeout: 3) else { return false }
        let marked = results.cells.containing(.image, identifier: "Question mark in a circle")
        if marked.firstMatch.exists { return marked.staticTexts[topic].firstMatch.exists }
        guard results.staticTexts["Menu Items"].exists else { return true }
        let heading = results.staticTexts["Help Topics"]
        return heading.exists
            && found.allElementsBoundByIndex.contains { $0.frame.minY > heading.frame.minY }
    }

    /// The viewer's own search. A viewer that was never open before and has no network can answer
    /// "Content is Unavailable" until it has Apple's own topics; the Help menu's search does not.
    func testTheViewersSearchFindsEveryTopic() {
        launch(.synthetic)
        choose("Help", "Purser Help")
        let field = viewer.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 30))
        for topic in topics {
            let result = viewer.scrollViews["Search Results"].staticTexts[topic].firstMatch
            wait("the search finds \(topic)", for: 60) {
                field.click()
                field.typeKey("a", modifierFlags: .command)
                field.typeText(topic + "\r")
                return result.waitForExistence(timeout: 5)
            }
        }
        // One is enough: the viewer has frozen, and the machine with it, after opening nine.
        let last = topics[topics.count - 1]
        viewer.scrollViews["Search Results"].staticTexts[last].firstMatch.click()
        XCTAssertTrue(viewer.webViews[last].waitForExistence(timeout: 15))
    }

    func testTheHelpButtonOpensItsTopic() {
        launch(.connect)
        let window = app.windows["Connect to Purser"]
        XCTAssertTrue(window.waitForExistence(timeout: 10))
        window.buttons["Help"].click()
        XCTAssertTrue(viewer.webViews["Connect to your server"].waitForExistence(timeout: 30))
    }

    func testKeyboardShortcuts() throws {
        launch(.synthetic)
        choose("Help", "Keyboard Shortcuts")
        let window = app.windows["Keyboard Shortcuts"]
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        let rows = window.descendants(matching: .any).matching(identifier: "shortcut")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        app.typeKey("f", modifierFlags: .command)
        app.typeText("sidebar")
        let sidebar = window.descendants(matching: .any)["Show or Hide Sidebar, Control-Command-S"]
        XCTAssertTrue(sidebar.waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 1)
        try auditNames()
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(window.waitForNonExistence(timeout: 5))
    }

    func testEveryItemOfThePurserAndHelpMenusWorksOrIsDimmed() {
        launch(.synthetic)
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10))
        for (menu, item, title) in [
            ("Purser", "About Purser", "About Purser"),
            ("Purser", "Settings…", "settings"),
            ("Purser", "Connect to a Server…", "Connect to Purser"),
            ("Help", "Keyboard Shortcuts", "Keyboard Shortcuts"),
            ("Help", "What's New", "What's New"),
            ("Help", "Report a Problem…", "Report a Problem"),
        ] {
            choose(menu, item)
            XCTAssertTrue(app.windows[title].waitForExistence(timeout: 10), item)
            app.typeKey("w", modifierFlags: .command)
            XCTAssertTrue(app.windows[title].waitForNonExistence(timeout: 5), item)
        }
        app.menuBars.menuBarItems["Purser"].click()
        XCTAssertFalse(app.menuBars.menuItems["Check for Updates…"].isEnabled)
        app.typeKey(.escape, modifierFlags: [])
    }

    func testReportAProblemCopiesTheLogs() {
        NSPasteboard.general.clearContents()
        launch(.synthetic)
        choose("Help", "Report a Problem…")
        let window = app.windows["Report a Problem"]
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        XCTAssertTrue(window.buttons["Open the Page on GitHub"].isEnabled)
        window.buttons["Copy Logs"].click()
        XCTAssertTrue(element("report.copied").waitForExistence(timeout: 20))
        let text = NSPasteboard.general.string(forType: .string) ?? ""
        XCTAssertTrue(text.hasPrefix("Purser for Mac "))
        XCTAssertTrue(text.contains("\nmacOS: "))
    }

    func testAboutShowsTheNotices() {
        launch(.synthetic)
        choose("Purser", "About Purser")
        let about = app.windows["About Purser"]
        XCTAssertTrue(about.waitForExistence(timeout: 5))
        about.buttons["Third-Party Notices"].click()
        let text = app.windows["Third-Party Notices"].textViews.firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        XCTAssertTrue((text.value as? String ?? "").contains("swift-openapi-runtime"))
    }
}
