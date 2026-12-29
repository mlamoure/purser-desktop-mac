import AppKit
import SwiftUI
import Synchronization
import Testing

@testable import PurserKit

private final class Count: Sendable {
    private let count = Mutex(0)

    var value: Int { count.withLock { $0 } }
    func add() { count.withLock { $0 += 1 } }
}

/// What must hold around the encryption key, a one-time code and the client secret in Settings.
@MainActor @Suite(.serialized) struct AdministratorSafetyTests {
    private static let secret = "synthetic-secret-value"

    private let key = EncryptionKey(value: secret, fingerprint: "0123456789ab")
    private let code = IssuedCode(
        reason: .reset, email: "sam@example.com", code: secret,
        address: "https://purser.example.com/reset-password", ends: .now)

    /// With preferences of its own, to look at all that is in them.
    private func session() async throws -> AppSession {
        let session = AppSession(
            connect: ConnectFlow(store: MemoryStore(), openURL: { _ in }),
            synthetic: SyntheticBackend(rows: 20), preferences: MemoryDefaults())
        session.start()
        await wait("signed in") { session.person != nil }
        return session
    }

    private func wait(_ what: Comment, until isTrue: () -> Bool) async {
        for _ in 0..<500 where !isTrue() { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(isTrue(), what)
    }

    /// The Settings window with both panes in it.
    private struct Settings {
        let controller: SettingsWindowController
        let window: NSWindow
        let users: UsersPane
        let security: SecurityPane
    }

    private func settings(_ session: AppSession) async throws -> Settings {
        let controller = SettingsWindowController(session: session)
        let window = try #require(controller.window)
        controller.update(true, true)
        let users = UsersPane(session: session)
        let security = SecurityPane(session: session)
        place(users.place, in: window)
        place(security.place, in: window)
        security.model.start()
        await wait("reads the settings") { security.model.settings != nil }
        return Settings(controller: controller, window: window, users: users, security: security)
    }

    private func place(_ place: PanePlace, in window: NSWindow) {
        let controller = NSViewController()
        controller.view = NSView(frame: NSRect(x: 0, y: 0, width: 840, height: 600))
        window.contentViewController?.addChild(controller)
        window.contentViewController?.view.addSubview(controller.view)
        place.controller = controller
    }

    /// Each sheet with a secret, opened the way the person opens it.
    private func sheets(_ settings: Settings) -> [(name: String, open: () -> Void)] {
        [
            ("encryption key", { settings.security.show(key, in: settings.window) }),
            ("single sign-on", { settings.security.changeSignOn() }),
            ("one-time code", { settings.users.showOnce(code, in: settings.window) }),
        ]
    }

    // MARK: Sheets

    @Test func everySheetWithASecretStaysOffTheDisk() async throws {
        let settings = try await settings(try await session())
        defer { settings.window.close() }
        #expect(!settings.window.isRestorable)
        for (name, open) in sheets(settings) {
            open()
            let sheet: NSWindow = try #require(settings.window.attachedSheet, "\(name)")
            #expect(!sheet.isRestorable, "\(name)")
            settings.window.endSheet(sheet)
        }
    }

    /// A sheet that is still open, or closing, stays as it is: the new one must stay off the disk.
    @Test func aSheetOnTopOfAnotherIsPrivateToo() throws {
        let window = NSWindow()
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let first = Text(verbatim: "1").present("First", in: window)
        Text(verbatim: "2").presentPrivately("Second", in: window)
        #expect(window.attachedSheet === first && first.isRestorable)
        let second = try #require(first.attachedSheet)
        #expect(!second.isRestorable)
        window.endSheet(first)
    }

    @Test func signingOutEndsEverySheetWithASecret() async throws {
        let session = try await session()
        for index in 0..<3 {
            let settings = try await settings(session)
            let (name, open) = sheets(settings)[index]
            weak var opened: NSWindow?
            autoreleasepool {
                open()
                opened = settings.window.attachedSheet
            }
            #expect(opened != nil, "\(name)")
            settings.controller.update(false, false)
            #expect(settings.window.attachedSheet == nil, "\(name)")
            #expect(settings.window.undoManager?.canUndo != true, "\(name)")
            await wait("the sheet is gone") { opened == nil }
            settings.window.close()
        }
    }

    @Test func whatArrivesAfterSigningOutIsNotShown() async throws {
        let settings = try await settings(try await session())
        defer { settings.window.close() }
        settings.security.place.controller = nil
        settings.users.place.controller = nil
        settings.security.show(key, in: settings.window)
        settings.users.showOnce(code, in: settings.window)
        #expect(settings.window.attachedSheet == nil)
    }

    @Test func theKeyIsForgottenHoweverItsSheetEnds() async throws {
        let shown = ShownSecret(key)
        try await expectForgotten(shown, EncryptionKeySheet(shown: shown) {})
    }

    @Test func theCodeIsForgottenHoweverItsSheetEnds() async throws {
        let shown = ShownSecret(code)
        try await expectForgotten(shown, OneTimeCodeSheet(shown: shown))
    }

    private func expectForgotten<Value>(
        _ shown: ShownSecret<Value>, _ sheet: some View
    ) async throws {
        let window = NSWindow()
        window.isReleasedWhenClosed = false
        defer { window.close() }
        sheet.presentPrivately("Secret", in: window)
        window.attachedSheet?.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        #expect(shown.value != nil)
        window.endSheet(try #require(window.attachedSheet))
        await wait("is forgotten") { shown.value == nil }
    }

    /// The panel is the system's own, and so is what is in it.
    @Test func signingOutEndsTheExportAndWritesNoFile() async throws {
        let session = try await session()
        let settings = try await settings(session)
        defer { settings.window.close() }
        let exports = Count()
        session.synthetic?.answer("/audit/export") { _ in
            exports.add()
            return APIAnswer(status: 200, body: Data("a".utf8), contentType: "text/csv")
        }
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).csv")
        let panel = AuditLogController.exportPanel()
        panel.directoryURL = file.deletingLastPathComponent()
        panel.nameFieldStringValue = file.lastPathComponent
        let content = try #require(panel.contentView)
        var answer: NSApplication.ModalResponse?
        settings.window.beginSheet(panel) {
            answer = $0
            settings.security.audit.finish(panel, $0)
        }
        #expect(settings.window.attachedSheet === panel)

        settings.controller.update(false, false)
        #expect(settings.window.attachedSheet == nil && answer == .cancel)
        #expect(panel.contentView === content)
        try await Task.sleep(for: .milliseconds(200))
        #expect(exports.value == 0)
        #expect(!FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
    }

    // MARK: Asked first

    /// Answers the pane's questions, and keeps them.
    @MainActor private final class Answers {
        var says = false
        var asked: [SettingsQuestion] = []
        var shown: [(title: String?, words: String)] = []

        var alerts: PaneAlerts {
            PaneAlerts(
                confirm: { [self] question, _ in
                    asked.append(question)
                    return says
                },
                show: { [self] error, title, _ in
                    shown.append((title, ErrorWords(error).sentence))
                })
        }
    }

    @Test func aShorterLimitAppliesOnlyWhenThePersonSaysSo() async throws {
        let settings = try await settings(try await session())
        defer { settings.window.close() }
        let (pane, answers) = (settings.security, Answers())
        pane.alerts = answers.alerts
        #expect(pane.model.settings?[.idle] == 8)
        try await pane.set(.idle, typed: "12")
        #expect(answers.asked.isEmpty && pane.model.settings?[.idle] == 12)

        await #expect(throws: CancellationError.self) { try await pane.set(.idle, typed: "1") }
        #expect(answers.asked.count == 1 && pane.model.settings?[.idle] == 12)
        answers.says = true
        try await pane.set(.idle, typed: "1")
        #expect(answers.asked.count == 2 && pane.model.settings?[.idle] == 1)

        // With no window to ask in, as when Settings was closed, nothing changes.
        pane.place.controller = nil
        await #expect(throws: CancellationError.self) { try await pane.set(.app, typed: "1") }
        #expect(answers.asked.count == 2 && pane.model.settings?[.app] == 90)
    }

    @Test func aFieldGoesBackWhenThePersonSaysNo() async {
        let draft = SettingDraft()
        draft.start("8")
        var asked = 0
        for _ in 1...2 {
            draft.text = "1"
            draft.commit(again: false) { _ in
                asked += 1
                throw CancellationError()
            }
            await wait("answered") { !draft.isSending }
            #expect(draft.text == "8" && draft.problem == nil)
        }
        #expect(asked == 2, "the same edit asks again")
    }

    @Test func signOnIsTurnedOffOnlyWhenThePersonSaysSo() async throws {
        let settings = try await settings(try await session())
        defer { settings.window.close() }
        let (pane, answers) = (settings.security, Answers())
        pane.alerts = answers.alerts
        func draft() throws -> SignOnDraft {
            SignOnDraft(try #require(pane.model.settings).signOn)
        }
        var first = try draft()
        first.issuer = "https://auth.example.com/"
        first.clientID = "purser"
        first.secret = Self.secret
        try await pane.save(first)
        #expect(answers.asked.isEmpty && pane.model.settings?.signOn.isEnabled == true)

        // Another secret alone may lock them out too.
        var secret = try draft()
        secret.secret = "another-secret"
        await #expect(throws: CancellationError.self) { try await pane.save(secret) }
        #expect(answers.asked.map(\.action) == ["Replace"])
        answers.asked = []

        var off = try draft()
        off.issuer = ""
        await #expect(throws: CancellationError.self) { try await pane.save(off) }
        #expect(answers.asked.count == 1 && pane.model.settings?.signOn.isEnabled == true)

        // Another provider without its secret is refused by the field, before any question.
        var other = try draft()
        other.issuer = "https://other.example.com/"
        let problem = await #expect(throws: FieldProblem.self) { try await pane.save(other) }
        #expect(problem?.field == "oidc_client_secret" && answers.asked.count == 1)

        answers.says = true
        try await pane.save(off)
        #expect(answers.asked.count == 2 && pane.model.settings?.signOn.isEnabled == false)
    }

    @Test func aResetWhoseAnswerIsLostSaysThatItMayHaveHappened() async throws {
        let session = try await session()
        let settings = try await settings(session)
        defer { settings.window.close() }
        session.synthetic?.answer("/users/{id}/password-reset") { _ in
            throw PurserError.unreachable("it took too long to answer")
        }
        let (pane, answers) = (settings.users, Answers())
        answers.says = true
        pane.alerts = answers.alerts
        pane.model.start()
        await wait("listed") { pane.model.users != nil }
        let sam = try #require(pane.model.users?.first { $0.email == "sam@example.com" })
        pane.perform(.resetPassword, on: sam)
        await wait("told") { !answers.shown.isEmpty }
        #expect(answers.shown.first?.title?.contains("may have been reset") == true)
        #expect(answers.shown.first?.words.contains("Reset it again") == true)

        // Nor on a window that no longer has the pane.
        pane.perform(.resetPassword, on: sam)
        pane.place.controller = nil
        try await Task.sleep(for: .milliseconds(200))
        #expect(answers.shown.count == 1 && settings.window.attachedSheet == nil)
    }

    /// The sheet closes: its button would only add them a second time.
    @Test func addingSomeoneWhoseAnswerIsLostSaysThatItMayHaveHappened() async throws {
        let session = try await session()
        let settings = try await settings(session)
        defer { settings.window.close() }
        session.synthetic?.answer("/users") { _ in
            throw PurserError.unreachable("it took too long to answer")
        }
        let (pane, answers) = (settings.users, Answers())
        pane.alerts = answers.alerts
        try await pane.add(email: "alex@example.com", role: .member, in: settings.window)
        await wait("told") { !answers.shown.isEmpty }
        #expect(answers.shown.first?.title == "alex@example.com may have been added.")
        #expect(answers.shown.first?.words.contains("Reset Password… on their row") == true)

        // Nor on a window that no longer has the pane.
        pane.place.controller = nil
        try await pane.add(email: "alex@example.com", role: .member, in: settings.window)
        try await Task.sleep(for: .milliseconds(200))
        #expect(answers.shown.count == 1)
    }

    // MARK: Where a secret must not be

    /// Showing the key leaves it in no log, preference, undo stack or pasteboard.
    @Test func showingTheKeyLeavesItNowhere() async throws {
        let session = try await session()
        let settings = try await settings(session)
        defer { settings.window.close() }
        let copies = NSPasteboard.general.changeCount
        settings.security.recordKey()
        await wait("shows the key") { settings.window.attachedSheet != nil }
        let sheet = try #require(settings.window.attachedSheet)
        sheet.contentView?.layoutSubtreeIfNeeded()
        let key = try #require(try await settings.security.model.readKey()).value
        #expect(!key.isEmpty)
        try await Task.sleep(for: .milliseconds(200))

        #expect(NSPasteboard.general.changeCount == copies, "only Copy puts it there")
        for window in [settings.window, sheet] {
            #expect(window.undoManager?.canUndo != true)
        }
        let log = await LogReport.collect(serverVersion: nil)
        #expect(!log.contains(key))
        session.preferences.set("kept", forKey: "looks")
        #expect("\(session.preferences.dictionaryRepresentation())".contains("kept"))
        for preferences in [session.preferences, .standard] {
            #expect(!"\(preferences.dictionaryRepresentation())".contains(key))
        }
        settings.window.endSheet(sheet)
    }

    /// Nor does describing what holds it, which is how a value gets into a log or an error.
    @Test func whatHoldsASecretPrintsWithoutIt() throws {
        var draft = SignOnDraft(
            SignOnSettings(
                isEnabled: false, issuer: nil, clientID: nil, isSecretSet: false,
                addsUnknown: false))
        draft.secret = Self.secret
        for value in [key, code, draft] as [Any] {
            var dumped = ""
            dump(value, to: &dumped)
            #expect(!"\(value) \(String(reflecting: value)) \(dumped)".contains(Self.secret))
        }
    }

    // MARK: Text of the server

    /// `Text("…\(name)")` would make a link of it.
    @Test func textOfTheServerIsNeverALinkInTheKeysSheet() throws {
        let name = "[x](https://b.example.com)"
        func picture(_ view: some View) throws -> Data {
            let image = try #require(ImageRenderer(content: view).nsImage)
            return try #require(image.tiffRepresentation)
        }
        func sheet(_ fingerprint: String) -> some View {
            EncryptionKeySheet(
                shown: ShownSecret(EncryptionKey(value: "key", fingerprint: fingerprint))
            ) {}
        }
        // As Markdown both would read "x".
        #expect(try picture(sheet(name)) != picture(sheet("[x](https://c.example.com)")))
    }
}
