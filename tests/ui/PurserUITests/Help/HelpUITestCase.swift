import XCTest

/// What the tests of About, Help and Keyboard Shortcuts share.
class HelpUITestCase: PurserUITestCase {
    /// The Mac's own viewer of help books.
    let viewer = XCUIApplication(bundleIdentifier: "com.apple.helpviewer")

    override func tearDown() async throws {
        viewer.terminate()
        try await super.tearDown()
    }

    func choose(_ menu: String, _ item: String) {
        app.menuBars.menuBarItems[menu].click()
        app.menuBars.menuItems[item].click()
    }

    func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    func wait(
        _ what: String, for seconds: TimeInterval = 20, file: StaticString = #filePath,
        line: UInt = #line,
        until isTrue: () -> Bool
    ) {
        let end = Date.now.addingTimeInterval(seconds)
        while !isTrue() {
            guard Date.now < end else { return XCTFail("not so: \(what)", file: file, line: line) }
            RunLoop.current.run(until: .now.addingTimeInterval(0.2))
        }
    }

    /// Text of the page the viewer shows, or of its list of results.
    func inViewer(_ text: String) -> XCUIElement {
        viewer.descendants(matching: .any).matching(
            .words(text)
        ).firstMatch
    }
}
