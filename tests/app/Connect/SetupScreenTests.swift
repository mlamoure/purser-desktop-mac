import AppKit
import SwiftUI
import Testing

@testable import PurserKit

/// The Connect window's setup steps, its version messages and the one-time code, off the screen.
@MainActor @Suite(.serialized) struct SetupScreenTests {
    init() { Spoken.start() }

    /// Without a server: every step's reads are answered from fixtures.
    private func session() async -> AppSession {
        let session = AppSession(
            connect: ConnectFlow(
                store: MemoryStore(), openURL: { _ in }, preferences: MemoryDefaults(),
                appVersion: "2027.1.0"),
            synthetic: SyntheticBackend(rows: 20), preferences: MemoryDefaults())
        session.start()
        #expect(await happens { session.person != nil })
        return session
    }

    /// The steps without their window, which is never visible here.
    private func at(_ step: SetupModel.Step?, _ session: AppSession) -> SetupScreen {
        let screen = SetupScreen(session: session)
        move(to: step, screen)
        return screen
    }

    private func move(to step: SetupModel.Step?, _ screen: SetupScreen) {
        screen.model.phase = .running
        screen.model.step = step
        screen.update(isVisible: true)
    }

    /// What VoiceOver finds in a view, once it says all of `wanted`.
    private func names(
        _ view: some View, _ wanted: [String], line: Int = #line
    ) async -> [Spoken] {
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.isReleasedWhenClosed = false
        window.setContentSize(ConnectView.size(showsSteps: true))
        var found: [Spoken] = []
        let areThere = await happens {
            window.contentView?.layoutSubtreeIfNeeded()
            found = Spoken.all(in: window.contentView)
            return wanted.allSatisfy { name in found.contains { $0.label == name } }
        }
        let missing = wanted.filter { name in !found.contains { $0.label == name } }
        #expect(areThere, "line \(line): no \(missing) in \(found.map(\.label))")
        return found
    }

    // MARK: Secrets

    @Test func theWindowIsNeverWrittenToDisk() async throws {
        let window = try #require(ConnectWindowController(session: await session()).window)
        #expect(!window.isRestorable)
    }

    @Test func closingTheWindowForgetsWhatWasTyped() async throws {
        let controller = ConnectWindowController(session: await session())
        let screen = controller.screen
        screen.administrator.setupCode = "ABCD-EFGH-JKLM-NPQR"
        screen.administrator.password = "synthetic pass"
        screen.token = "synthetic-token"
        controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        #expect(screen.administrator.setupCode.isEmpty && screen.administrator.password.isEmpty)
        #expect(screen.token.isEmpty)
    }

    /// The person turns to another server, whose step must not start with this one's secrets.
    @Test func leavingTheStepForgetsWhatWasTyped() async throws {
        let screen = at(nil, await session())
        screen.administrator.email = "admin@example.com"
        screen.administrator.password = "synthetic pass"
        screen.update(isVisible: false)
        #expect(screen.administrator == AdministratorDraft())
    }

    @Test func theKeyGoesWithItsStepAndWithTheWindow() async throws {
        let screen = at(.key, await session())
        #expect(await happens { screen.key?.value != nil })
        let shown = try #require(screen.key)
        screen.isKeyStored = true
        screen.update(isVisible: false)
        #expect(shown.value == nil && screen.key == nil && !screen.isKeyStored)

        // It is read again for the person who comes back, who has to say again that it is stored.
        screen.update(isVisible: true)
        #expect(await happens { screen.key?.value != nil })
        let again = try #require(screen.key)
        #expect(!screen.isKeyStored)
        move(to: .feed, screen)
        #expect(again.value == nil && screen.key == nil)
    }

    @Test func aKeyThatComesAfterTheWindowClosedIsDropped() async throws {
        let screen = at(.key, await session())
        screen.update(isVisible: false)
        try await Task.sleep(for: .milliseconds(300))
        #expect(screen.key == nil)
    }

    @Test func theKeyIsNotConfirmedBeforeItIsStored() async throws {
        let screen = at(.key, await session())
        #expect(await happens { screen.key?.value != nil })
        screen.confirmKey()
        #expect(!screen.isWorking && screen.model.step == .key)
        screen.isKeyStored = true
        screen.confirmKey()
        #expect(await happens { screen.model.step == .feed })
    }

    /// The steps in a window of their own, with the keyboard in its field number `index`.
    private func typing(
        _ text: String, into index: Int, of screen: SetupScreen
    ) async throws -> NSWindow {
        let host = NSHostingController(
            rootView: SetupView(screen: screen, chooseServer: {})
                .environment(\.values, screen.session.values))
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        window.setContentSize(ConnectView.size(showsSteps: true))
        screen.place.controller = host
        try await type(text, into: index, in: window)
        return window
    }

    /// `isUndone` is whether the field has Undo at all.
    private func type(
        _ text: String, into index: Int, in window: NSWindow, isUndone: Bool = true
    ) async throws {
        func fields(_ view: NSView) -> [NSTextField] {
            if let field = view as? NSTextField { return field.isEditable ? [field] : [] }
            return view.subviews.flatMap(fields)
        }
        var found: [NSTextField] = []
        #expect(
            await happens {
                window.contentView?.layoutSubtreeIfNeeded()
                found = window.contentView.map(fields) ?? []
                return found.count > index && found[index].isEnabled
            })
        window.makeFirstResponder(try #require(found.count > index ? found[index] : nil))
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        if isUndone { #expect(editor.undoManager?.canUndo == true, "there is something to undo") }
    }

    /// Presses Command-Z and Shift-Command-Z where the person is until nothing is left, and gives
    /// all that the field said meanwhile.
    private func undone(in window: NSWindow) async throws -> Set<String> {
        // Once SwiftUI has emptied the field.
        try await Task.sleep(for: .milliseconds(200))
        var said: Set<String> = []
        func look() { said.insert((window.firstResponder as? NSTextView)?.string ?? "") }
        look()
        for manager in [window.firstResponder?.undoManager, window.undoManager] {
            while let manager, manager.canUndo {
                manager.undo()
                look()
            }
            while let manager, manager.canRedo {
                manager.redo()
                look()
            }
        }
        return said
    }

    @Test func undoNeverBringsBackASetupCode() async throws {
        let code = "ABCD-EFGH-JKLM-NPQR"
        let screen = at(nil, await session())
        // Closed with a code in the field, and opened again.
        let window = try await typing(code, into: 0, of: screen)
        defer { window.close() }
        #expect(await happens { screen.administrator.setupCode == code })
        screen.update(isVisible: false)
        screen.update(isVisible: true)
        #expect(try await undone(in: window) == [""])

        try await type(code, into: 0, in: window)
        #expect(await happens { screen.administrator.setupCode == code })
        screen.administrator.email = "admin@example.com"
        screen.administrator.password = "synthetic pass"
        screen.createAdministrator()
        #expect(await happens { !screen.isWorking })
        #expect(try await undone(in: window) == [""])
        #expect(screen.administrator == AdministratorDraft())

        // The password has the keyboard when Return sends it.
        let password = "synthetic pass"
        try await type(password, into: 2, in: window, isUndone: false)
        #expect(await happens { screen.administrator.password == password })
        screen.update(isVisible: false)
        screen.update(isVisible: true)
        #expect(try await undone(in: window) == [""])

        // Left for the next field.
        try await type(code, into: 0, in: window)
        try await type("admin@example.com", into: 1, in: window)
        #expect(try await !undone(in: window).contains(code))
        #expect(screen.administrator.setupCode == code)
    }

    @Test func undoNeverBringsBackASetupToken() async throws {
        let token = "c2V0dXAtdG9rZW4="
        let session = await session()
        session.synthetic?.answer("/connections") { _ in
            .synthetic(Data(#"{"id":"c1"}"#.utf8), status: 201)
        }
        session.synthetic?.answer("/connections/c1/sync") { _ in .synthetic(Data("{}".utf8)) }
        let screen = at(.feed, session)
        let window = try await typing(token, into: 0, of: screen)
        defer { window.close() }
        #expect(await happens { screen.token == token })
        screen.update(isVisible: false)
        screen.update(isVisible: true)
        #expect(try await undone(in: window) == [""])

        try await type(token, into: 0, in: window)
        #expect(await happens { screen.token == token })
        screen.connectFeed()
        #expect(await happens { screen.model.feed == .fetched && !screen.isWorking })
        #expect(try await undone(in: window) == [""])
        #expect(screen.token == "")
    }

    // MARK: Signing out during the setup

    /// The Connect window at the setup's last steps, with a sheet on it.
    private func signsOut(
        _ step: SetupModel.Step, _ open: (SetupScreen, AppSession, NSWindow) async throws -> Void
    ) async throws {
        let session = await session()
        session.setup.accounts = SettingsServer(session).map(ConnectionsModel.init)
        let controller = ConnectWindowController(session: session)
        let window = try #require(controller.window)
        defer { window.close() }
        move(to: step, controller.screen)
        window.contentView?.layoutSubtreeIfNeeded()
        controller.update()
        try await open(controller.screen, session, window)
        let sheet = try #require(window.attachedSheet)
        session.end()
        #expect(await happens { window.attachedSheet == nil })
        #expect(sheet.contentViewController == nil, "what was in it is gone")
    }

    @Test func signingOutEndsTheSheetsOfTheSetup() async throws {
        let shown = ShownToken(OneTimeToken(value: "purser-example"))
        try await signsOut(.agent) { screen, _, _ in screen.createToken() }
        try await signsOut(.agent) { _, session, window in
            OneTimeTokenSheet(shown: shown, settings: ServerSettingsModel(session: session))
                .presentPrivately("API Token", in: window)
            window.attachedSheet?.contentView?.layoutSubtreeIfNeeded()
        }
        #expect(await happens { shown.value == nil })
        try await signsOut(.map) { screen, session, window in
            var waiting: SetupAccount?
            #expect(
                await happens {
                    waiting = SetupAccountsTable.rows(
                        session.setup.accounts, hasToday: session.today != nil)?.first(
                            where: \.canMap)
                    return waiting != nil
                })
            screen.map(try #require(waiting))
            #expect(window.attachedSheet != nil, "Map… opens for every account that has it")
        }
    }

    /// The account's form starts from today: the household's, not the Mac's.
    @Test func nothingIsMappedBeforeTheHouseholdsDayIsKnown() async throws {
        let backend = SyntheticBackend(rows: 20)
        backend.answer("/clock") { _ in throw URLError(.timedOut) }
        let session = AppSession(
            connect: ConnectFlow(
                store: MemoryStore(), openURL: { _ in }, preferences: MemoryDefaults(),
                appVersion: "2027.1.0"),
            synthetic: backend, preferences: MemoryDefaults())
        session.start()
        #expect(await happens { session.person != nil })
        session.setup.accounts = SettingsServer(session).map(ConnectionsModel.init)
        let controller = ConnectWindowController(session: session)
        let window = try #require(controller.window)
        defer { window.close() }
        move(to: .map, controller.screen)
        window.contentView?.layoutSubtreeIfNeeded()
        controller.update()
        func ready(_ hasToday: Bool) -> SetupAccount? {
            SetupAccountsTable.rows(session.setup.accounts, hasToday: hasToday)?
                .first(where: \.canMap)
        }
        #expect(await happens { ready(true) != nil })
        #expect(session.today == nil && ready(false) == nil, "Map… is not offered")
        controller.screen.map(try #require(ready(true)))
        #expect(window.attachedSheet == nil)
    }

    /// Made while the person signed out: the Connect window is still there, and so is its pane.
    @Test func aTokenMadeForTheLastSignInIsNotShown() async throws {
        let session = await session()
        let controller = ConnectWindowController(session: session)
        let window = try #require(controller.window)
        defer { window.close() }
        let tokens = controller.screen.tokens
        let reads = session.reads
        tokens.showOnce(OneTimeToken(value: "purser-example"), of: reads, in: window)
        window.endSheet(try #require(window.attachedSheet))
        session.end()
        tokens.showOnce(OneTimeToken(value: "purser-example"), of: reads, in: window)
        #expect(window.attachedSheet == nil)
        // Nor once somebody has signed in again.
        session.start()
        tokens.showOnce(OneTimeToken(value: "purser-example"), of: reads, in: window)
        #expect(window.attachedSheet == nil)
    }

    // MARK: What VoiceOver finds

    @Test func everyStepIsNamedOnce() async throws {
        let session = await session()
        let screen = at(nil, session)
        let expected: [(SetupModel.Step?, [String])] = [
            (nil, ["Setup code", "Email", "Password (8+ characters)", "Create Admin"]),
            (.key, ["I have stored this key somewhere safe", "Continue"]),
            (.feed, ["Setup token", "Connect & Fetch", "Skip for Now"]),
            (.map, ["Bank accounts", "Go Back", "Continue"]),
            (.history, ["Import…", "Go Back", "Skip for Now"]),
            (.agent, ["Create Agent Token…", "Go Back"]),
        ]
        for (step, wanted) in expected {
            move(to: step, screen)
            if step == .key { #expect(await happens { screen.key != nil }) }
            let said = await names(
                SetupView(screen: screen, chooseServer: {})
                    .environment(\.values, session.values), wanted)
            #expect(said.filter(\.isSaidTwice).map(\.label) == [])
        }
    }

    @Test func theOneTimeCodeSheetIsNamedOnce() async throws {
        let said = await names(
            ResetSheet(help: { URL(string: "https://docs.example.com/password") }) { _ in },
            [
                "Email", "One-time code", "New password (8+ characters)", "New password again",
                "Set Password",
                "Step-by-Step Help",
            ])
        #expect(said.filter(\.isSaidTwice).map(\.label) == [])
    }

    // MARK: The link

    /// Nobody can sign in on the web of a new server, so the web alone would be a dead end.
    @Test func bothWaysToALinkAreSaid() async throws {
        let session = await session()
        let model = ConnectModel(ConnectFlow(store: MemoryStore(), openURL: { _ in }))
        #expect(model.page == .link)
        let view = ConnectView(
            model: model, screen: at(nil, session), useCode: {}, openURL: { _ in }, close: {})
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.isReleasedWhenClosed = false
        window.setContentSize(ConnectView.size(showsSteps: false))
        var said: [String] = []
        let areThere = await happens {
            window.contentView?.layoutSubtreeIfNeeded()
            said = Spoken.texts(in: window.contentView)
            return said.contains(ConnectWords.linkHelp) && said.contains(ConnectWords.linkCommand)
        }
        #expect(areThere, "\(said)")
        #expect(ConnectWords.linkHelp.contains("Connect a device"))
        #expect(ConnectWords.newServerHelp.contains("purser admin connect-link"))
        // After a reinstall the web page has no administrator either.
        let changed = ConnectWords.identityHelp("purser.example.com")
        #expect(changed.contains("Connect a device"))
        #expect(changed.contains("purser admin connect-link"))
    }

    // MARK: The browser

    /// Before it opens, and only for a server whose certificate the Mac does not check itself.
    @Test func aCertificateTheBrowserDoesNotKnowIsSaidFirst() async throws {
        let pin = String(repeating: "0123456789abcdef", count: 4)
        let address = "purser://connect?url=https://purser.example.com"
        let session = await session()
        for (link, isSaid) in [("\(address)&fp=sha256:\(pin)", true), (address, false)] {
            let preferences = MemoryDefaults()
            Pairing(link: try ConnectLink(parsing: link), deviceName: "Mac").save(to: preferences)
            let flow = ConnectFlow(
                store: MemoryStore(), openURL: { _ in }, preferences: preferences,
                appVersion: "2027.1.0")
            flow.resume()
            let model = ConnectModel(flow)
            #expect(
                await happens {
                    model.update()
                    return model.page == .signIn
                })
            let view = ConnectView(
                model: model, screen: at(nil, session), useCode: {}, openURL: { _ in }, close: {})
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.isReleasedWhenClosed = false
            window.setContentSize(ConnectView.size(showsSteps: false))
            let help =
                isSaid
                ? ConnectWords.signInHelpUnknown("purser.example.com")
                : ConnectWords.signInHelp("purser.example.com")
            var texts: [String] = []
            let isThere = await happens {
                window.contentView?.layoutSubtreeIfNeeded()
                texts = Spoken.texts(in: window.contentView)
                return texts.contains(help)
            }
            #expect(isThere, "\(texts)")
            let names = Spoken.all(in: window.contentView).map(\.label) + texts
            for words in [ConnectWords.unknownToBrowser, ConnectWords.trustedAddress] {
                #expect(names.contains(words) == isSaid, "\(words) in \(names)")
            }
        }
    }

    // MARK: Versions

    private func model(_ problem: VersionProblem) -> ConnectModel {
        ConnectModel(
            ConnectFlow(
                store: MemoryStore(), openURL: { _ in }, preferences: MemoryDefaults(),
                appVersion: problem.app,
                discover: { _, _ in throw DiscoveryProblem.version(problem) }
            ))
    }

    @Test(arguments: [
        ("2027.1.0", "2027.1.1", "2027.1.1", true, "Purser for Mac needs an update"),
        ("2027.1.0", "2026.12.9", "2026.12.6", false, "The server needs an update"),
    ])
    func aVersionProblemIsAPageOfItsOwn(
        app: String, server: String, oldest: String, updatesApp: Bool, heading: String
    ) async throws {
        let problem = try #require(
            VersionProblem(VersionWindow(app: app, server: server, oldestClient: oldest)))
        #expect(problem.updatesApp == updatesApp && ConnectWords.versions(problem) == heading)
        let model = model(problem)
        model.link = "https://purser.example.com"
        model.submitLink()
        #expect(
            await happens {
                model.update()
                return model.page == .version(problem)
            })
        #expect(model.versionServer == "purser.example.com" && model.problems.isEmpty)
        // Try Again asks the same server, and Cancel leads back to the link.
        model.tryAgain()
        #expect(model.isChecking)
        #expect(
            await happens {
                model.update()
                return !model.isChecking
            })
        #expect(model.page == .version(problem) && model.canGoBack)
        model.goBack()
        #expect(model.page == .link && model.link == "https://purser.example.com")
    }

    @Test func aServerOneReleaseAheadThatStillTakesThisAppHasNoPage() {
        let ahead = VersionWindow(app: "2027.1.0", server: "2027.1.1", oldestClient: "2027.1.0")
        #expect(VersionProblem(ahead) == nil)
    }

    @Test func aServerWithoutAReadableVersionIsSaidPlainly() async throws {
        let problem = try #require(
            VersionProblem(VersionWindow(app: "2027.1.0", server: "newest", oldestClient: nil)))
        #expect(!problem.updatesApp && problem.server == nil)
        #expect(ConnectWords.versions(problem) == "The server's version cannot be read")
    }
}
