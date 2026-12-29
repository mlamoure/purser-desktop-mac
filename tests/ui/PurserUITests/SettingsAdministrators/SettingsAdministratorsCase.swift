import XCTest

/// What the tests and the pictures of Settings › Users and › Security share.
class SettingsAdministratorsCase: PurserUITestCase {
    var window: XCUIElement { app.windows.matching(identifier: "settings").firstMatch }
    var sheet: XCUIElement { window.sheets.firstMatch }
    var entries: XCUIElementQuery { window.tables["audit"].tableRows }

    /// What VoiceOver says for the nth entry: its first cell has the whole sentence.
    func spoken(_ index: Int) -> String {
        entries.element(boundBy: index).cells.firstMatch.label
    }

    func user(_ email: String) -> XCUIElement {
        window.tables["users"].cells.matching(
            NSPredicate(format: "label BEGINSWITH %@", email)
        ).firstMatch
    }

    func text(_ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(
            .words(words)
        ).firstMatch
    }

    func code() throws -> String {
        let shown = sheet.descendants(matching: .any).matching(identifier: "code.text").firstMatch
        return try XCTUnwrap(shown.value as? String)
    }

    func wait(_ what: String, until isTrue: @escaping () -> Bool) {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in isTrue() }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: 10), .completed, what)
    }

    /// A button's words, which AppKit gives as a title and SwiftUI as a label.
    func name(_ button: XCUIElement) -> String {
        button.title.isEmpty ? button.label : button.title
    }

    func replace(_ field: XCUIElement, with words: String) {
        field.click()
        app.typeKey("a", modifierFlags: .command)
        field.typeText(words)
    }

    func isEnabled(_ menu: String, _ item: String) -> Bool {
        app.menuBars.menuBarItems[menu].click()
        defer { app.typeKey(.escape, modifierFlags: []) }
        return app.menuBars.menuItems[item].firstMatch.isEnabled
    }

    func openSettings() {
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10))
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(window.waitForExistence(timeout: 5))
    }

    func show(_ pane: String) {
        app.toolbars.buttons[pane].click()
        XCTAssertTrue(app.windows[pane].waitForExistence(timeout: 5), pane)
    }

    func open(_ pane: String) {
        launch(.synthetic)
        openSettings()
        show(pane)
    }

    func openAuditLog() {
        window.radioButtons["Audit Log"].click()
        wait("the log") { self.entries.count > 0 }
    }

    /// Settings remembers its pane, also for the tests that follow.
    func leaveSettings() { show("General") }

    /// Presses Tab until `control` has the keyboard.
    func tab(to control: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<40 {
            if hasKeyboard(control) { return }
            app.typeKey(.tab, modifierFlags: [])
        }
        let stops = (0..<12).map { _ in
            app.typeKey(.tab, modifierFlags: [])
            let focused = app.descendants(matching: .any)
                .matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
            return focused.exists ? "\(focused.elementType.rawValue) \(name(focused))" : "nothing"
        }
        XCTFail("Tab does not reach \(control), only \(stops)", file: file, line: line)
    }

    private func hasKeyboard(_ element: XCUIElement) -> Bool {
        element.exists && element.value(forKey: "hasKeyboardFocus") as? Bool ?? false
    }
}
