import AppKit
import PurserKit
import SwiftUI

/// The Connect window: one small window, which shows the step `session.connect` is at (DESIGN.md
/// §3). The question whether to trust a server is a sheet on it. Setting up a new server goes on in
/// it, with more room and the steps at the left.
@MainActor
final class ConnectWindowController: NSWindowController, NSWindowDelegate {
    private static var shared: ConnectWindowController?

    let model: ConnectModel
    let screen: SetupScreen
    private let session: AppSession
    private var following: Task<Void, Never>?
    private var sheet: ConfirmSheet?
    /// When the browser was opened, while it is waited for.
    private var waitingSince: Date?
    /// Opened from the menu over a working connection, so being connected does not close it.
    private var staysOpen = false
    /// The person has closed the window on this one.
    private var readProblem: ConnectProblem?

    /// The setup's steps are shown, and brought the window forward when they came.
    private var isInSetup = false
    /// From when it is shown until it is closed: also while it is in the Dock or the app is hidden.
    private var isOpen = false
    /// What the sign-in read with, by which one that ended or was replaced is known.
    private var reads: Reads?

    private var connect: ConnectFlow { session.connect }
    private var size: CGSize { ConnectView.size(showsSteps: model.showsSteps) }

    init(session: AppSession) {
        self.session = session
        model = ConnectModel(session.connect, setup: session.setup)
        screen = SetupScreen(session: session)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: ConnectView.size(showsSteps: false)),
            styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: true)
        super.init(window: window)
        window.title = "Connect to Purser"
        window.setAccessibilityIdentifier("connect")
        window.isReleasedWhenClosed = false
        // The setup takes and shows secrets in it.
        window.keepOffDisk()
        window.tabbingMode = .disallowed
        window.delegate = self
        let content = NSHostingController(
            rootView: ConnectView(
                model: model, screen: screen, useCode: { [weak self] in self?.useCode() },
                openURL: { NSWorkspace.shared.open($0) },
                close: { [weak self] in self?.close() }))
        // VoiceOver meets the hosting view as a group, which has no name of its own.
        content.view.setAccessibilityLabel(window.title)
        window.contentViewController = content
        window.setContentSize(size)
        screen.place.controller = content
        screen.signIn = { [weak self] in
            // Closed meanwhile, the window opens no browser by itself.
            guard let self, isOpen else { return }
            model.administratorCreated()
            update()
        }
        window.center()
        NotificationCenter.default.addObserver(
            self, selector: #selector(cameBack), name: NSApplication.didBecomeActiveNotification,
            object: nil)
        following = Task { [weak self, model, session, connect = session.connect] in
            struct Seen: Equatable, Sendable {
                let page: ConnectModel.Page
                let setupStep: SetupModel.Step?
                let showsSteps: Bool
                let step: ConnectStep
                let linkProblem: ConnectProblem?
                let isMemoryOnly: Bool
                let reads: ObjectIdentifier?
            }
            let changes = Observations {
                Seen(
                    page: model.page, setupStep: model.setup?.step, showsSteps: model.showsSteps,
                    step: connect.step, linkProblem: connect.linkProblem,
                    isMemoryOnly: connect.tokenIsMemoryOnly,
                    reads: session.reads.map(ObjectIdentifier.init))
            }
            for await _ in changes { self?.update() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    isolated deinit { following?.cancel() }

    // MARK: From the rest of the app

    private static func controller(_ session: AppSession) -> ConnectWindowController {
        if let shared, shared.session === session { return shared }
        let new = ConnectWindowController(session: session)
        shared = new
        return new
    }

    /// Shows the window at the step the connection is at.
    static func show(session: AppSession) {
        let controller = controller(session)
        controller.staysOpen = session.connect.step == .signedIn
        controller.present()
    }

    /// A `purser://connect` link, whether it started the app or found it running. The window shows
    /// only when there is something to ask or to say: a link for the paired server is neither.
    static func open(link: URL, session: AppSession) {
        let controller = controller(session)
        controller.model.open(link.absoluteString)
        NSApp.activate()
        controller.update()
        let needsPerson = session.stage == .signedOut || session.connect.linkProblem != nil
        if needsPerson { controller.present() }
    }

    /// Called when a sign-in begins to be used. The window stays when it still has something to say.
    static func closeWhenDone() { shared?.closeWhenDone() }

    /// Signed out here, and the server could not be told.
    static func showStillListed(session: AppSession) {
        let controller = controller(session)
        controller.update()
        controller.model.signedOutButStillListed()
        if controller.model.isStillListed { controller.present() }
    }

    // MARK: Following the connection

    /// Also called at once where the next turn is too late.
    func update() {
        model.update()
        noteSignIn()
        if connect.linkProblem == nil { readProblem = nil }
        noteBrowser()
        noteQuestion()
        noteSetup()
        if session.setup.holdsWindows { return }
        guard connect.step == .signedIn, window?.isVisible == true || hasSomethingToSay else {
            return
        }
        if hasSomethingToSay { comeForward() } else if !staysOpen { close() }
    }

    /// The setup's sheets are the person's who was signed in: a new token shows in one of them.
    private func noteSignIn() {
        guard reads !== session.reads else { return }
        if reads != nil {
            endSheet()
            window?.endEverySheet()
        }
        reads = session.reads
    }

    /// The steps come forward once, also when the window was closed while the browser was open.
    private func noteSetup() {
        let isIn = model.page == .steps
        if isIn, !isInSetup { comeForward() }
        isInSetup = isIn
        resize()
        // What was typed for one server is gone when the person turns to another.
        screen.update(isVisible: isOpen && (isIn || model.page == .administrator))
    }

    /// Its top stays where it is, and its middle.
    private func resize() {
        guard let window, let content = window.contentView, content.frame.size != size else {
            return
        }
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        frame.origin = NSPoint(
            x: window.frame.midX - frame.width / 2, y: window.frame.maxY - frame.height)
        if let room = window.screen?.visibleFrame {
            frame.origin.x = max(room.minX, min(frame.origin.x, room.maxX - frame.width))
            frame.origin.y = max(room.minY, frame.origin.y)
        }
        window.setFrame(frame, display: true)
    }

    // MARK: A one-time code

    private func useCode() {
        guard let window, window.attachedSheet == nil else { return }
        let setup = session.setup
        ResetSheet(help: { setup.passwordHelp }) { try await setup.setPassword($0) }
            .presentPrivately(ResetSheet.title, in: window)
    }

    private var hasSomethingToSay: Bool {
        connect.linkProblem != readProblem || model.page == .memoryOnly
    }

    func closeWhenDone() {
        update()
        if hasSomethingToSay || model.choosesServer { comeForward() } else { close() }
    }

    /// In front of the windows that open in this turn.
    private func comeForward() {
        Task { [weak self] in self?.present() }
    }

    override func showWindow(_ sender: Any?) {
        isOpen = true
        super.showWindow(sender)
    }

    private func present() {
        let isBack = !isOpen
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        if isBack { model.windowIsBack() }
        noteSetup()
        // One that came while the window was closed.
        noteQuestion()
    }

    /// The app comes to the front when the browser is done, and not when it only took too long.
    private func noteBrowser() {
        if case .waiting = connect.step {
            waitingSince = waitingSince ?? Date()
        } else if let since = waitingSince {
            waitingSince = nil
            if -since.timeIntervalSinceNow < 595 { Self.bringAppForward() }
        }
    }

    /// The browser is in front, and macOS lets no app take that place for itself: asked with
    /// `NSApp.activate()`, it does nothing. Opening the app that is already running does it.
    private static func bringAppForward() {
        NSApp.activate()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(
            at: Bundle.main.bundleURL, configuration: configuration)
    }

    @objc private func cameBack() {
        if window?.isVisible == true { model.cameBack() }
    }

    // MARK: The question

    private func noteQuestion() {
        guard case .confirm(let link, let version) = connect.step else { return endSheet() }
        if let sheet, sheet.link == link {
            return sheet.show(problem: connect.linkProblem?.sentence)
        }
        endSheet()
        guard let window else { return }
        let question = ConfirmSheet(
            link: link, version: version, replaced: connect.server?.hostLine
        ) { [weak self] trusts in
            self?.answer(trusts, to: link)
        }
        sheet = question
        if !window.isVisible { showWindow(nil) }
        window.beginSheet(question.makeWindow())
        question.show(problem: connect.linkProblem?.sentence)
    }

    private func answer(_ trusts: Bool, to link: ConnectLink) {
        if trusts { model.trust(link) } else { model.declineServer() }
        update()
    }

    private func endSheet() {
        guard let sheet else { return }
        self.sheet = nil
        if let shown = sheet.view.window { window?.endSheet(shown) }
    }

    func windowDidEndSheet(_ notification: Notification) { model.windowIsBack() }

    // MARK: Closing

    func windowWillClose(_ notification: Notification) {
        (staysOpen, isOpen) = (false, false)
        readProblem = connect.linkProblem
        model.windowClosed()
        screen.update(isVisible: false)
        // The person closed it instead of waiting for the server.
        if model.isChecking { model.goBack() }
    }
}
