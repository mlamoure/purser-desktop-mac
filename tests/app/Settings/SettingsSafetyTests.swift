import AppKit
import SwiftUI
import Testing

@testable import PurserKit

/// What must hold around addresses that get ledger events, and around secrets, in Settings.
@MainActor @Suite struct SettingsSafetyTests {

    private func session() async -> AppSession {
        let session = AppSession(
            options: LaunchOptions(environment: ["PURSER_SYNTHETIC": "1"]), openURL: { _ in })
        session.synthetic?.answerSettings(.administrator)
        session.start()
        await wait("knows who is signed in") { session.person != nil }
        return session
    }

    private func wait(_ what: Comment, until isTrue: () -> Bool) async {
        #expect(await happens(isTrue), what)
    }

    private func show(_ controller: NSViewController) -> NSWindow {
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        controller.view.layoutSubtreeIfNeeded()
        return window
    }

    // MARK: Addresses that get ledger events

    private let a = "https://a.example.com"
    private let b = "https://b.example.com"

    @Test func anAddressThatWasAllowedAgainCanBeRemovedAgain() async {
        let draft = SettingDraft()
        var allowed = "\(a)\n\(b)"
        var sent: [String] = []
        let apply: (String) async throws -> Void = {
            sent.append($0)
            allowed = $0
        }
        draft.start(allowed, isList: true)
        for round in 1...2 {
            draft.text = a
            draft.commit(again: false, apply)
            await wait("is sent") { !draft.isSending }
            #expect(sent.count == round, "removing it is sent every time")
            draft.applies(allowed, isFocused: false)
            #expect(draft.text == a)
            // Its request is allowed.
            allowed = "\(a)\n\(b)"
            draft.applies(allowed, isFocused: false)
            #expect(draft.text == allowed)
        }
    }

    @Test func anEditOfAListThatChangedMeanwhileIsNotSent() async {
        let draft = SettingDraft()
        var sent: [String] = []
        draft.start("\(a)\n\(b)", isList: true)
        draft.text = "\(a)\n\(b)\nhttps://c.example.com"
        // Somebody else took an address away.
        draft.applies(a, isFocused: true)
        #expect(draft.text == a && draft.problem == SettingDraft.changedMeanwhile)
        draft.commit(again: false) { sent.append($0) }
        #expect(sent.isEmpty)
        #expect(draft.problem == SettingDraft.changedMeanwhile, "still said after leaving")
        // The next edit starts from the list as it is.
        draft.text = "\(a)\nhttps://c.example.com"
        draft.commit(again: true) { sent.append($0) }
        await wait("is sent") { !draft.isSending }
        #expect(sent == ["\(a)\nhttps://c.example.com"] && draft.problem == nil)
    }

    @Test func whatIsTypedInAPlainFieldStaysWhenItsValueChanges() async {
        let draft = SettingDraft()
        draft.start("5")
        draft.text = "3"
        draft.applies("7", isFocused: true)
        #expect(draft.text == "3" && draft.problem == nil)
        var sent: [String] = []
        draft.commit(again: false) { sent.append($0) }
        await wait("is sent") { !draft.isSending }
        #expect(sent == ["3"])
    }

    // MARK: Signing out

    /// Each sheet with a secret, opened the way the person opens it.
    private func secretSheets(_ session: AppSession, in window: NSWindow) async throws
        -> [(name: String, open: () -> Void)]
    {
        let controller = NSViewController()
        controller.view = NSView(frame: NSRect(x: 0, y: 0, width: 840, height: 600))
        window.contentViewController?.addChild(controller)
        window.contentViewController?.view.addSubview(controller.view)
        let general = GeneralPane(session: session)
        general.place.controller = controller
        let agents = AgentsAPIPane(session: session)
        agents.place.controller = controller
        agents.events.model.start()
        await wait("reads the webhooks") { agents.events.model.webhooks != nil }
        let hook = try #require(agents.events.model.webhooks?.first)
        return [
            ("password", { general.changePassword() }),
            ("new webhook", { agents.events.add(.generic) }),
            ("new webhook for OpenClaw", { agents.events.add(.openClaw) }),
            ("webhook", { agents.events.edit(hook) }),
            (
                "token",
                {
                    agents.tokens.showOnce(
                        OneTimeToken(value: "purser-example"), of: session.reads, in: window)
                }
            ),
        ]
    }

    /// Whether what stands after these words on their line is drawn in a color, not in a grey.
    private func hasColor(after words: String, in sheet: NSWindow) -> Bool {
        guard let view = sheet.contentView, let frame = Spoken.frame(of: words, in: view),
            let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return false }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let line = view.convert(sheet.convertFromScreen(frame), from: nil)
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        let top = view.isFlipped ? line.minY : view.bounds.height - line.maxY
        return (0..<Int(60 * scale)).contains { x in
            (0..<Int(line.height * scale)).contains { y in
                let color = bitmap.colorAt(
                    x: Int(line.maxX * scale) + x, y: Int(top * scale) + y)
                return (color?.usingColorSpace(.sRGB)?.saturationComponent ?? 0) > 0.3
                    && (color?.alphaComponent ?? 0) > 0.5
            }
        }
    }

    /// Somebody who forgot the password is signed in here, and has a code from an administrator.
    @Test func theOneTimeCodeIsTakenFromTheSheetForThePassword() async throws {
        Spoken.start()
        let session = await session()
        let content = NSViewController()
        content.view = NSView(frame: NSRect(x: 0, y: 0, width: 840, height: 600))
        let window = show(content)
        defer { window.close() }
        let general = GeneralPane(session: session)
        general.place.controller = content
        general.account.start()
        await wait("the account") { !general.account.email.isEmpty }
        general.changePassword()
        let first = try #require(window.attachedSheet)
        await wait("words that look like a link") {
            first.contentView?.layoutSubtreeIfNeeded()
            return hasColor(after: PasswordWords.administrator + " ", in: first)
        }
        await wait("the way to it") {
            first.contentView?.layoutSubtreeIfNeeded()
            return Spoken.press(PasswordWords.oneTimeCode, in: first.contentView)
        }
        await wait("the sheet for the code") {
            window.attachedSheet.map { $0 !== first } == true
        }
        let second = try #require(window.attachedSheet)
        #expect(!second.isRestorable)
        await wait("whose code it is") {
            second.contentView?.layoutSubtreeIfNeeded()
            return Spoken.texts(in: second.contentView).contains(general.account.email)
        }
        window.endSheet(second)
    }

    @Test func everySheetWithASecretStaysOffTheDisk() async throws {
        let session = await session()
        let content = NSViewController()
        content.view = NSView(frame: NSRect(x: 0, y: 0, width: 840, height: 600))
        let window = show(content)
        defer { window.close() }
        for (name, open) in try await secretSheets(session, in: window) {
            open()
            let sheet: NSWindow = try #require(
                window.frontSheet === window ? nil : window.frontSheet, "\(name)")
            #expect(!sheet.isRestorable, "\(name)")
            window.endSheet(sheet)
        }
    }

    @Test func signingOutEndsEverySheetAndForgetsWhatWasInIt() async throws {
        let session = await session()
        let controller = SettingsWindowController(session: session)
        let window = try #require(controller.window)
        defer { window.close() }
        controller.update(true, true)
        for index in 0..<5 {
            weak var opened: NSWindow?
            weak var question: NSWindow?
            let sheets = try await secretSheets(session, in: window)
            autoreleasepool {
                sheets[index].open()
                opened = window.attachedSheet
                // A question on top of it.
                let alert = NSWindow(
                    contentViewController: NSHostingController(rootView: Text(verbatim: "?")))
                window.frontSheet.beginSheet(alert)
                question = alert
            }
            #expect(opened != nil && opened?.attachedSheet === question, "\(sheets[index].name)")
            window.undoManager?.registerUndo(withTarget: window) { _ in }
            #expect(window.undoManager?.canUndo == true)

            controller.update(false, false)
            #expect(window.attachedSheet == nil && window.undoManager?.canUndo != true)
            controller.update(true, true)
            #expect(window.attachedSheet == nil)
            await wait("sheet \(index) is gone") { opened == nil && question == nil }
        }
    }

    @Test func signingOutForgetsTheTokenThatShows() async throws {
        let session = await session()
        let controller = SettingsWindowController(session: session)
        let window = try #require(controller.window)
        defer { window.close() }
        controller.update(true, true)
        let shown = ShownToken(OneTimeToken(value: "purser-example"))
        OneTimeTokenSheet(shown: shown, settings: ServerSettingsModel(session: session))
            .presentPrivately("API Token", in: window)
        window.attachedSheet?.contentView?.layoutSubtreeIfNeeded()
        controller.update(false, false)
        await wait("is forgotten") { shown.value == nil }
    }

    @Test func aTokenThatArrivesAfterSigningOutIsNotShown() async throws {
        let session = await session()
        let controller = SettingsWindowController(session: session)
        let window = try #require(controller.window)
        defer { window.close() }
        controller.update(true, true)
        let pane = TokensPane(
            session: session, settings: ServerSettingsModel(session: session), place: PanePlace())
        pane.showOnce(OneTimeToken(value: "purser-example"), of: session.reads, in: window)
        #expect(window.attachedSheet == nil)
    }

    // MARK: The token that shows once

    private func tokenSheet() async -> (shown: ShownToken, window: NSWindow) {
        let session = await session()
        let content = NSViewController()
        content.view = NSView(frame: NSRect(x: 0, y: 0, width: 840, height: 600))
        let window = show(content)
        let shown = ShownToken(OneTimeToken(value: "purser-example-value"))
        OneTimeTokenSheet(shown: shown, settings: ServerSettingsModel(session: session))
            .presentPrivately("API Token", in: window)
        return (shown, window)
    }

    /// Settings and the setup of a new server show this one sheet.
    @Test func theTokenComesWithItsWarning() async throws {
        Spoken.start()
        let (_, window) = await tokenSheet()
        defer { window.close() }
        await wait("the warning") {
            window.attachedSheet?.contentView?.layoutSubtreeIfNeeded()
            return Spoken.texts(in: window.attachedSheet?.contentView).contains(TokenWords.pasted)
        }
        #expect(TokenWords.pasted.contains("model provider"))
        #expect(TokenWords.pasted.contains("If you lose it, create a new one under Settings"))
    }

    @Test func theTokenIsForgottenHoweverItsSheetEnds() async throws {
        let (shown, window) = await tokenSheet()
        defer { window.close() }
        window.attachedSheet?.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        #expect(shown.value != nil)
        window.endSheet(try #require(window.attachedSheet))
        await wait("is forgotten") { shown.value == nil }
    }

    @Test func returnClosesTheTokenOnlyOnceItWasCopied() async throws {
        let (shown, window) = await tokenSheet()
        defer { window.close() }
        let sheet = try #require(window.attachedSheet)
        sheet.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        func pressReturn() throws {
            let event = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: sheet.windowNumber, context: nil, characters: "\r",
                    charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
            _ = sheet.performKeyEquivalent(with: event)
        }
        try pressReturn()
        try pressReturn()
        try await Task.sleep(for: .milliseconds(100))
        #expect(shown.value != nil && window.attachedSheet === sheet)
        shown.copied()
        // Done is the default button once the sheet has drawn that it was copied.
        await wait("is closed") {
            sheet.contentView?.layoutSubtreeIfNeeded()
            if window.attachedSheet === sheet { try? pressReturn() }
            return shown.value == nil && window.attachedSheet == nil
        }
    }

    // MARK: Text of the server

    @Test func textOfTheServerIsNeverALink() throws {
        let name = "[x](https://b.example.com) **bold**"
        func picture(_ view: some View) throws -> Data {
            let image = try #require(ImageRenderer(content: view).nsImage)
            return try #require(image.tiffRepresentation)
        }
        #expect(
            try picture(SettingHelp(name))
                == picture(
                    Text(verbatim: name).font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 500, alignment: .leading)))
        #expect(
            try picture(Text(verbatim: name)) != picture(Text(LocalizedStringKey(name))),
            "a link looks different")
    }

    @Test func aSecretIsCopiedForThisMacOnly() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let selector = #selector(NSPasteboard.prepareForNewContents(with:))
        let method = try #require(
            class_getInstanceMethod(object_getClass(pasteboard), selector))
        let original = method_getImplementation(method)
        defer { method_setImplementation(method, original) }
        typealias Prepare = @convention(c) (NSPasteboard, Selector, UInt) -> Int
        var asked: [UInt] = []
        let spy: @convention(block) (NSPasteboard, UInt) -> Int = {
            asked.append($1)
            return unsafeBitCast(original, to: Prepare.self)($0, selector, $1)
        }
        method_setImplementation(method, imp_implementationWithBlock(spy))
        CopyButton.copy("purser-example-value", isSecret: true, to: pasteboard)
        #expect(asked == [NSPasteboard.ContentsOptions.currentHostOnly.rawValue])
        #expect(pasteboard.string(forType: .string) == "purser-example-value")
    }
}
