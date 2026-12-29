import AppKit
import XCTest

/// The downloaded app in /Applications, started as a person starts it: no test launch options, and
/// what it stored before counts. tests/release/install.py puts it there and runs one test at a time;
/// in the ordinary suite there is no such app, so these skip.
final class InstalledAppTests: ConnectUITestCase {
    private static let url = URL(filePath: "/Applications/Purser.app")
    private var expected: Expected!

    /// What the harness says about the app it installed.
    private struct Expected: Decodable {
        let build: String
        /// The app is marked as downloaded, so macOS asks before its first start.
        let isQuarantined: Bool
        /// Otherwise macOS may start a downloaded app without asking.
        let isGatekeeperOn: Bool
    }

    override func setUp() async throws {
        guard let text = ProcessInfo.processInfo.environment["PURSER_INSTALLED"] else {
            throw XCTSkip("only for tests/release/install.py")
        }
        try await super.setUp()
        expected = try JSONDecoder().decode(Expected.self, from: Data(text.utf8))
        use(XCUIApplication(url: Self.url))
    }

    func testTheFirstInstallSignsInAndStaysSignedIn() throws {
        open(asksFirst: expected.isQuarantined)
        if expected.isQuarantined { allowTheDownload() }
        XCTAssertTrue(window.waitForExistence(timeout: 30), "the Connect window did not open")
        try expectTheInstalledBuild()
        pair()
        openBrowser()
        try completeCopiedSignIn()
        expectSignedIn()
        expectNoQuestion()
        quit()

        open()
        expectSignedIn()
        XCTAssertFalse(window.exists)
        expectNoQuestion()
        quit()
    }

    /// After the harness replaced the app by a newer build.
    func testTheReplacedAppIsStillSignedIn() throws {
        open(asksFirst: expected.isQuarantined)
        if expected.isQuarantined { allowTheDownload() }
        expectSignedIn()
        XCTAssertFalse(window.exists)
        try expectTheInstalledBuild()
        expectNoQuestion()
        quit()
    }

    // MARK: Helpers

    /// As the Finder does it. It does not wait for the answer, which comes only after Gatekeeper's
    /// question, and this test is what answers that.
    private func open(asksFirst: Bool = false) {
        XCTContext.runActivity(named: "Open \(Self.url.path)") { _ in
            NSWorkspace.shared.openApplication(at: Self.url, configuration: .init()) { _, error in
                if let error { print("macOS did not open the app: \(error)") }
            }
        }
        if !asksFirst {
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30))
        }
    }

    /// "Purser is an app downloaded from the internet. Are you sure you want to open it?"
    private func allowTheDownload() {
        let system = XCUIApplication(bundleIdentifier: "com.apple.coreservices.uiagent")
        let button = system.buttons["Open"].firstMatch
        let isOffered = button.waitForExistence(timeout: expected.isGatekeeperOn ? 60 : 20)
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = "gatekeeper"
        picture.lifetime = .keepAlways
        add(picture)
        if !isOffered && !expected.isGatekeeperOn {
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30))
            return
        }
        XCTAssertTrue(
            isOffered,
            "Gatekeeper did not offer to open it: \(system.debugDescription.prefix(1500))")
        button.click()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30))
    }

    private func expectTheInstalledBuild() throws {
        let running = NSRunningApplication.runningApplications(
            withBundleIdentifier: "io.github.mlamoure.Purser")
        XCTAssertEqual(running.map(\.bundleURL?.path), [Self.url.path], "another copy runs")
        let info = NSDictionary(contentsOf: Self.url.appending(path: "Contents/Info.plist"))
        XCTAssertEqual(info?["CFBundleVersion"] as? String, expected.build)
    }

    /// Neither the Keychain's question nor another one of the system's is on the screen. The app
    /// would wait for the Keychain, so a moment is enough after it is signed in.
    private func expectNoQuestion() {
        for agent in ["com.apple.SecurityAgent", "com.apple.UserNotificationCenter"] {
            let system = XCUIApplication(bundleIdentifier: agent)
            XCTAssertFalse(
                system.windows.firstMatch.waitForExistence(timeout: 2), "\(agent) asks something")
        }
    }

    private func quit() {
        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 15), "it did not quit")
    }
}
