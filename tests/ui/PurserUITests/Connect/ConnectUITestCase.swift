import AppKit
import XCTest

/// A person at the Connect window.
class ConnectUITestCase: PurserUITestCase {
    var window: XCUIElement { app.windows["Connect to Purser"] }
    /// The question whether to trust a server.
    var question: XCUIElement { window.sheets.firstMatch }

    func element(_ id: String) -> XCUIElement {
        window.descendants(matching: .any)[id].firstMatch
    }

    /// What VoiceOver says for it, or what it shows.
    func words(_ id: String) -> String {
        let found = element(id)
        guard found.exists else { return "" }
        let label = found.label
        return label.isEmpty ? found.value as? String ?? "" : label
    }

    // MARK: Links

    var host: String { "purser.suite.test:8443" }

    /// The suite's link with the last digit of its fingerprint changed.
    var otherPin: String {
        String(suite.link.dropLast()) + (suite.link.hasSuffix("0") ? "1" : "0")
    }

    /// The same machine under another address: another server to the app.
    var otherServer: String {
        suite.link.replacingOccurrences(of: "purser.suite.test", with: "127.0.0.1")
    }

    /// As VoiceOver says a link's fingerprint.
    func spoken(_ link: String) -> String {
        let digits = Array(link.suffix(64)).map(String.init)
        return stride(from: 0, to: 64, by: 4).map { digits[$0..<$0 + 4].joined(separator: " ") }
            .joined(separator: ", ")
    }

    /// Opens a link as a browser does, with the app closed or running.
    func openLink(_ link: String) throws {
        XCTAssertTrue(NSWorkspace.shared.open(try XCTUnwrap(URL(string: link))))
    }

    // MARK: Steps

    /// Pastes a link or an address into the field and presses Return.
    func submit(_ text: String) {
        let field = window.textFields["connect.link"]
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        field.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeKey("v", modifierFlags: .command)
        app.typeKey(.return, modifierFlags: [])
    }

    func pair() {
        submit(suite.link)
        let trust = question.buttons["connect.trust"]
        XCTAssertTrue(trust.waitForExistence(timeout: 20))
        trust.click()
        XCTAssertTrue(element("connect.signIn").waitForExistence(timeout: 10))
    }

    /// Up to the open browser, whose address is then on the clipboard.
    func openBrowser() {
        element("connect.signIn").click()
        let copy = element("connect.copySignInLink")
        XCTAssertTrue(copy.waitForExistence(timeout: 20))
        // The browser came to the front.
        app.activate()
        copy.click()
        wait("the sign-in link is copied") {
            NSPasteboard.general.string(forType: .string)?.contains("/oauth/authorize?") == true
        }
    }

    /// Where the next key goes.
    func expectKeyboard(
        on id: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        wait("the keyboard is on \(id)", seconds: 5, file: file, line: line) {
            element(id).value(forKey: "hasKeyboardFocus") as? Bool == true
        }
    }

    func expectSignedIn(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(
            app.windows["main"].waitForExistence(timeout: 30), "no page is open",
            file: file, line: line)
    }

    func wait(
        _ what: String, seconds: Double = 15, file: StaticString = #filePath, line: UInt = #line,
        until isTrue: () -> Bool
    ) {
        let end = Date(timeIntervalSinceNow: seconds)
        while !isTrue() {
            if Date() > end {
                return XCTFail(
                    "not in time: \(what); windows: "
                        + "\(app.windows.allElementsBoundByIndex.map(\.title)), "
                        + "problem: \(words("connect.problem"))", file: file, line: line)
            }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        }
    }

    func expect(
        problem part: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        wait("the problem names “\(part)”", seconds: 30, file: file, line: line) {
            words("connect.problem").contains(part)
        }
    }
}
