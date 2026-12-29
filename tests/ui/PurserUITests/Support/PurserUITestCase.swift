import AppKit
import XCTest

/// How a test's app starts.
enum StartMode: Sendable {
    /// Signed in to the synthetic server, with a token of its own.
    case signedIn
    /// Without a server: the app answers itself from fixtures.
    case synthetic
    /// As on a new Mac, before any server is known.
    case connect
}

extension NSPredicate {
    /// Elements of any kind whose name or text has these words, or starts with them.
    ///
    /// The value of a date field is a date and that of a scroll bar a number. macOS 26 cannot look for
    /// words in those, and leaves the test waiting for its answer: only texts are asked for theirs.
    static func words(_ words: String, atStart: Bool = false) -> NSPredicate {
        let types: [XCUIElement.ElementType] = [
            .staticText, .textField, .textView, .link, .image, .group, .other,
        ]
        let has = atStart ? "BEGINSWITH" : "CONTAINS"
        return NSPredicate(
            format: "label \(has) %@ OR (elementType IN %@ AND value \(has) %@)", words,
            types.map(\.rawValue), words)
    }
}

/// The base of every UI test. It refuses to run outside a test machine.
@MainActor
class PurserUITestCase: XCTestCase {
    private(set) var suite: SuiteConfiguration!
    private(set) var server: SuiteServer!
    private(set) var app: XCUIApplication!

    /// Windows come back from the last run only where a test is about that.
    var restoresWindows = false
    /// What a test starts the app with besides, such as a preference.
    var launchArguments: [String] = []

    /// The class whose tests run now.
    private static var begun: ObjectIdentifier?

    override func setUp() async throws {
        continueAfterFailure = false
        suite = try SuiteConfiguration.load()
        // A window's size, the open windows and the preferences an earlier class left would
        // otherwise make a class depend on what ran before it.
        if Self.begun != ObjectIdentifier(Self.self) {
            _ = try MachineHelper.forget.ask()
            Self.begun = ObjectIdentifier(Self.self)
        }
        server = try SuiteServer(suite)
    }

    override func tearDown() async throws {
        app?.terminate()
        app = nil
        // The tests share one server, so each leaves it as it found it.
        if let server {
            for action in [
                SuiteControl.restoreAuthority, .refuseSockets(false), .named("cleanup", [:]),
            ] {
                try server.control(action)
            }
        }
    }

    /// What Accessibility Inspector would find, by name. An empty cell of a table is no finding: it
    /// has nothing to say, as the ⋯ column has nothing beside a row that is not selected.
    ///
    /// The system stops an audit after some seconds. `oneByOne` gives each kind its own, for a page
    /// with several whole tables.
    func auditNames(
        oneByOne: Bool = false, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let kinds: [XCUIAccessibilityAuditType] = [
            .sufficientElementDescription, .hitRegion, .elementDetection,
        ]
        for kind in oneByOne ? kinds : [XCUIAccessibilityAuditType(kinds)] {
            try audit(kind, file: file, line: line)
        }
    }

    private func audit(
        _ kinds: XCUIAccessibilityAuditType, file: StaticString, line: UInt
    ) throws {
        var found: [String] = []
        try app.performAccessibilityAudit(for: kinds) { issue in
            let element = issue.element
            if let element, element.elementType == .cell, element.label.isEmpty,
                (element.value as? String ?? "").isEmpty,
                element.descendants(matching: .any).count == 0
            {
                return true
            }
            // The toolbar's own » button is the system's: it has a label, and the app cannot add to it.
            if let element, element.elementType == .popUpButton,
                element.label == "more toolbar items"
            {
                return true
            }
            let what = element?.debugDescription ?? "?"
            found.append("\(issue.compactDescription): \(what.prefix(250))")
            return true
        }
        XCTAssertEqual(found, [], file: file, line: line)
    }

    /// Edit › Undo as the menu has it: its title, and whether it can be chosen. The menu is closed
    /// again.
    func undoItem() -> (title: String, isEnabled: Bool) {
        let edit = app.menuBars.menuBarItems["Edit"]
        edit.click()
        let item = edit.menuItems.matching(NSPredicate(format: "title BEGINSWITH 'Undo'"))
            .firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "no Undo in the Edit menu")
        defer { app.typeKey(.escape, modifierFlags: []) }
        return (item.title, item.isEnabled)
    }

    /// After a change was saved: ⌘Z is about typing only (DESIGN.md §6).
    func undoIsDimmed(file: StaticString = #filePath, line: UInt = #line) {
        let undo = undoItem()
        XCTAssertEqual(undo.title, "Undo", file: file, line: line)
        XCTAssertFalse(undo.isEnabled, "a saved change has no ⌘Z", file: file, line: line)
    }

    /// Whether this page is in the front window. The system reads a window's title and subtitle as
    /// one: a page with a subtitle has more after its name.
    func isInFront(_ page: String) -> Bool {
        let title = app.windows.firstMatch.title
        guard title.hasPrefix(page) else { return false }
        let rest = title.dropFirst(page.count).first { !$0.isWhitespace }
        return rest.map { !$0.isLetter && !$0.isNumber } ?? true
    }

    /// The window that shows this page, in front or not. Its title may go on with a subtitle.
    func window(of page: String) -> XCUIElement {
        app.windows.matching(
            NSPredicate(format: "identifier == 'main' AND title BEGINSWITH %@", page)
        ).firstMatch
    }

    /// Starts the app. `page` is the page's route, as `PURSER_START` takes it, `scene` another
    /// synthetic household than the recorded one, and `environment` what a page's own synthetic
    /// data asks for. Without a page it is the Overview, not the windows an earlier test's sign-out
    /// closed, which the app brings back at the next sign-in.
    @discardableResult
    func launch(
        _ start: StartMode, page: String? = nil, scene: String? = nil,
        environment: [String: String] = [:]
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-ApplePersistenceIgnoreState", restoresWindows ? "NO" : "YES"]
        app.launchArguments += launchArguments
        let isAlone = start != .connect && !restoresWindows
        app.launchEnvironment["PURSER_START"] = page ?? (isAlone ? "overview" : nil)
        switch start {
        case .signedIn:
            app.launchEnvironment["PURSER_TEST_LINK"] = suite.link
            do {
                app.launchEnvironment["PURSER_TEST_REFRESH_TOKEN"] = try server.refreshToken()
            } catch {
                XCTFail("could not sign in for the test: \(error.localizedDescription)")
            }
        case .synthetic:
            app.launchEnvironment["PURSER_SYNTHETIC"] = "1"
            app.launchEnvironment["PURSER_SYNTHETIC_SCENE"] = scene
        case .connect:
            // Forgets a server that an earlier test on this machine paired with.
            app.launchEnvironment["PURSER_TEST_UNPAIRED"] = "1"
        }
        app.launchEnvironment.merge(environment) { $1 }
        self.app = app
        app.launch()
        return app
    }

    /// Takes a copy of the app that `launch` did not start, such as the installed one.
    func use(_ app: XCUIApplication) { self.app = app }

    func control(_ action: SuiteControl) throws { try server.control(action) }

    /// Signs out the app that `launch(.signedIn)` started, and no other device.
    func revokeDevice() throws {
        let token = app.launchEnvironment["PURSER_TEST_REFRESH_TOKEN"]
        try control(.revoke(XCTUnwrap(token, "the app was not started signed in")))
    }

    /// Completes the sign-in whose address the Connect window's Copy Sign-In Link copied.
    func completeCopiedSignIn() throws {
        let copied = NSPasteboard.general.string(forType: .string)
        let url = try XCTUnwrap(copied.flatMap(URL.init(string:)), "no sign-in link was copied")
        try server.completeSignIn(url)
    }
}
