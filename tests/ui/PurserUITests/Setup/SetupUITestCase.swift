import AppKit
import XCTest

/// A person in front of a server that nobody has set up. It needs that server:
/// `scripts/ui --os 27 --profile new SetupTests`.
class SetupUITestCase: ConnectUITestCase {
    /// Hides a setup that an earlier test on this machine left half done.
    override func setUp() async throws {
        try await super.setUp()
        launchArguments = ["-SetupInProgress", "none"]
    }

    static let member = (email: "sam@example.com", password: "synthetic password 2")

    /// Makes the server new again. `person` gives it an administrator and a member with a code.
    @discardableResult
    func newServer(_ action: String = "empty") throws -> [String: Any] {
        do {
            return try server.control(
                .named("new-server", ["action": action, "password": suite.password]))
        } catch let failure as SuiteServer.Failure
            where failure.localizedDescription.contains("not a new server")
        {
            throw XCTSkip("only with --profile new")
        }
    }

    func setupCode() throws -> String { try XCTUnwrap(newServer()["setup_code"] as? String) }

    /// The sign-ins the server holds open.
    func openSessions() throws -> Int { try XCTUnwrap(newServer("sessions")["count"] as? Int) }

    func say(version: String? = nil, oldest: String? = nil) throws {
        var body: [String: String] = [:]
        body["version"] = version
        body["oldest"] = oldest
        try control(.named("version", body))
    }

    // MARK: Steps

    /// Up to the step that creates the administrator.
    func trustServer() {
        submit(suite.link)
        let trust = question.buttons["connect.trust"]
        XCTAssertTrue(trust.waitForExistence(timeout: 20))
        trust.click()
    }

    /// Types into the field that has the keyboard.
    func type(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        app.typeKey("a", modifierFlags: .command)
        app.typeKey("v", modifierFlags: .command)
    }

    func key(_ key: XCUIKeyboardKey, _ flags: XCUIElement.KeyModifierFlags = []) {
        app.typeKey(key, modifierFlags: flags)
    }

    /// From the first field to Return, with nothing but the keyboard.
    func createAdministrator(_ code: String) {
        expectKeyboard(on: "setup.code")
        type(code)
        key(.tab)
        type(suite.email)
        key(.tab)
        type(suite.password)
        key(.return)
    }

    /// The suite's server has Purser's own certificate, so the app does not open the browser by itself.
    func signInOnceMore() throws {
        let signIn = element("connect.signIn")
        XCTAssertTrue(signIn.waitForExistence(timeout: 30))
        signIn.click()
        let copy = element("connect.copySignInLink")
        XCTAssertTrue(copy.waitForExistence(timeout: 30))
        app.activate()
        copy.click()
        wait("the sign-in link is copied") {
            NSPasteboard.general.string(forType: .string)?.contains("/oauth/authorize?") == true
        }
        try completeCopiedSignIn()
    }

    func expect(step heading: String, file: StaticString = #filePath, line: UInt = #line) {
        wait("the step \(heading)", seconds: 30, file: file, line: line) {
            words("connect.heading") == heading
        }
    }

    func recordKey() {
        let stored = element("key.stored")
        XCTAssertTrue(stored.waitForExistence(timeout: 20))
        stored.click()
        wait("Continue is ready") { element("setup.continue").isEnabled }
        key(.return, .command)
    }

    func skip() {
        XCTAssertTrue(element("setup.skip").waitForExistence(timeout: 10))
        element("setup.skip").click()
    }

    /// Starts the app again as a person does: what is stored counts, and nothing else.
    func relaunch() {
        app.terminate()
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["PURSER_TEST_UNPAIRED"] = nil
        app.launch()
    }

    func tab(to id: String, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<30 {
            if element(id).exists, element(id).value(forKey: "hasKeyboardFocus") as? Bool == true {
                return
            }
            key(.tab)
        }
        XCTFail("Tab does not reach \(id)", file: file, line: line)
    }
}
