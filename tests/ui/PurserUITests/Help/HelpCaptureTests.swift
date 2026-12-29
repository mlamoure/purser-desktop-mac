import AppKit
import XCTest

/// Pictures of what is not a page: About, Help, Keyboard Shortcuts, and the icon where the Mac
/// shows it. The web has nothing beside them, so they are in the run's result bundle.
final class HelpCaptureTests: HelpUITestCase {
    func testWindows() throws {
        launch(.signedIn)
        wait("the Overview is in front") { isInFront("Overview") }
        for (menu, item, title) in [
            ("Purser", "About Purser", "About Purser"),
            ("Help", "Keyboard Shortcuts", "Keyboard Shortcuts"),
            ("Help", "What's New", "What's New"),
            ("Help", "Report a Problem…", "Report a Problem"),
        ] {
            choose(menu, item)
            let window = app.windows[title]
            XCTAssertTrue(window.waitForExistence(timeout: 10))
            if title == "About Purser" {
                _ = window.staticTexts["about.server"].waitForExistence(timeout: 5)
            }
            picture(title, of: window)
            checkAccessibility(title)
            app.typeKey("w", modifierFlags: .command)
        }
    }

    func testHelp() {
        launch(.synthetic)
        choose("Help", "Purser Help")
        XCTAssertTrue(inViewer("Work in the register").waitForExistence(timeout: 30))
        picture("Help", of: viewer.windows.firstMatch)
        inViewer("Work in the register").click()
        XCTAssertTrue(inViewer("Add a transaction").waitForExistence(timeout: 10))
        picture("Help topic", of: viewer.windows.firstMatch)
    }

    /// Our menus have no icons, and macOS 26 gives its own commands some: the app turns them off by a
    /// setting that Apple does not document, so a system update may bring them back.
    func testMenus() {
        launch(.synthetic, page: "account:Joint Checking")
        XCTAssertTrue(
            app.windows.firstMatch.outlines.element(boundBy: 1).waitForExistence(timeout: 20))
        for title in [
            "Purser", "File", "Edit", "View", "Go", "Account", "Transaction", "Agent", "Window",
            "Help",
        ] {
            app.menuBars.menuBarItems[title].click()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.5))
            let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            picture.name = "Menu \(title)"
            picture.lifetime = .keepAlways
            add(picture)
            app.typeKey(.escape, modifierFlags: [])
        }
    }

    func testTheIcon() throws {
        launch(.synthetic)
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10))
        let running = NSRunningApplication.runningApplications(
            withBundleIdentifier: "io.github.mlamoure.Purser")
        let bundle = try XCTUnwrap(running.first?.bundleURL)
        let dock = XCUIApplication(bundleIdentifier: "com.apple.dock")
        let tile = dock.descendants(matching: .dockItem)["Purser"].firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 10))
        NSWorkspace.shared.activateFileViewerSelecting([bundle])
        let finder = XCUIApplication(bundleIdentifier: "com.apple.finder")
        XCTAssertTrue(finder.windows.firstMatch.waitForExistence(timeout: 10))
        for (name, style) in [("light", XCUIDevice.Appearance.light), ("dark", .dark)] {
            setAppearance(style, of: finder.windows.firstMatch)
            // The test machines hide the Dock until the pointer is at the screen's edge.
            let window = finder.windows.firstMatch
            let screen = try XCTUnwrap(NSScreen.main).frame
            let corner = window.coordinate(withNormalizedOffset: .zero)
            // macOS 26 does not always take the first move for one to the edge, and macOS 27 can need
            // more than a second there.
            wait("the Dock is there") {
                for up in [40.0, 1.0] {
                    corner.withOffset(
                        CGVector(
                            dx: screen.midX - window.frame.minX,
                            dy: screen.height - up - window.frame.minY)
                    ).hover()
                }
                for _ in 1...8 {
                    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.5))
                    if tile.frame.maxY <= screen.height { return true }
                }
                return false
            }
            let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            picture.name = "Dock and Finder--\(name)"
            picture.lifetime = .keepAlways
            add(picture)
        }
        XCUIDevice.shared.appearance = .light
    }

    private func picture(_ title: String, of window: XCUIElement) {
        for (name, style) in [("light", XCUIDevice.Appearance.light), ("dark", .dark)] {
            setAppearance(style, of: window)
            let picture = XCTAttachment(screenshot: window.screenshot())
            picture.name = "\(title)--\(name)"
            picture.lifetime = .keepAlways
            add(picture)
        }
        XCUIDevice.shared.appearance = .light
    }
}
