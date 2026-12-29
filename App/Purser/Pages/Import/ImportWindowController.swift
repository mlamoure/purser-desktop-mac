import AppKit
import PurserKit
import SwiftUI

/// The Import window. There is one: an import is a task of its own, from a file to its result
/// (DESIGN.md §5). Nothing of the file outlives it.
@MainActor
final class ImportWindowController: NSWindowController, NSWindowDelegate {
    private static var shared: ImportWindowController?
    static let defaultSize = NSSize(width: 900, height: 700)
    static let minimumSize = NSSize(width: 800, height: 600)

    let flow: ImportFlow
    let screen: ImportScreen
    let inertBar = InertTitlebarBar()
    private let session: AppSession
    private var following: Task<Void, Never>?
    private var isAsking = false
    /// What was said last, so that nothing is said twice.
    private var said = ImportSpeech()

    init(session: AppSession) {
        self.session = session
        flow = ImportFlow(session: session)
        screen = ImportScreen(flow: flow, defaults: session.preferences)
        // Its fields come and go with the steps, as those of a main window do with the pages.
        let window = MainWindow(
            contentRect: NSRect(origin: .zero, size: Self.defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered,
            defer: true)
        super.init(window: window)
        connect()
        // Also when this window has closed by then.
        flow.mayHaveWritten = { UndoableWrite.clearEveryWindow() }
        window.title = "Import"
        window.setAccessibilityIdentifier("import")
        window.isReleasedWhenClosed = false
        // An import does not come back after a quit: its file is not kept.
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.delegate = self
        let content = NSHostingController(
            rootView: ImportView(screen: screen)
                .frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height))
        // The views set the window's least size: one that is set on the window itself is lost.
        content.sizingOptions = [.minSize]
        content.view.setAccessibilityLabel(window.title)
        window.contentViewController = content
        window.addTitlebarAccessoryViewController(inertBar)
        inertBar.show(session.isInert)
        window.setContentSize(Self.defaultSize)
        window.center()
        window.registerForDraggedTypes([.fileURL])
        follow()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    isolated deinit { following?.cancel() }

    // MARK: From the rest of the app

    private static func controller(_ session: AppSession) -> ImportWindowController {
        if let shared, shared.session === session { return shared }
        let new = ImportWindowController(session: session)
        shared = new
        return new
    }

    /// File › Import…: the window, and its open panel unless an import is under way in it.
    static func show(session: AppSession) {
        guard session.stage == .signedIn else { return }
        let controller = controller(session)
        controller.present()
        if !controller.flow.isUnfinished, !controller.flow.isReading { controller.chooseFile() }
    }

    /// A file that was dropped on a main window or on the Dock icon.
    static func open(_ url: URL, session: AppSession) {
        guard session.stage == .signedIn else { return }
        let controller = controller(session)
        controller.present()
        controller.take(url)
    }

    private func present() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    // MARK: What the views ask for

    private func connect() {
        screen.chooseFile = { [weak self] in self?.chooseFile() }
        screen.pasteText = { [weak self] in self?.pasteText() }
        screen.importAnother = { [weak self] in
            self?.flow.reset()
            self?.chooseFile()
        }
        screen.importNow = { [weak self] in self?.importNow() }
        screen.close = { [weak self] in self?.window?.performClose(nil) }
        screen.open = { (NSApp.delegate as? AppDelegate)?.show($0) }
        screen.openSettings = { (NSApp.delegate as? AppDelegate)?.showSettings(pane: $0) }
    }

    func chooseFile() {
        guard let window, window.attachedSheet == nil, !flow.isLocked else { return }
        let panel = NSOpenPanel()
        panel.message = "Choose a Quicken for Mac data file, a QIF file, or a CSV export."
        panel.prompt = "Choose"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { [weak self] answer in
            if answer == .OK, let url = panel.url { self?.take(url) }
        }
    }

    private func pasteText() {
        guard let window, window.attachedSheet == nil else { return }
        ImportPasteSheet { [flow] in flow.paste($0) }.present(in: window)
    }

    /// Reads another file. Choices made for the one before are not dropped without asking.
    func take(_ url: URL) {
        guard flow.isUnfinished else { return flow.choose(url) }
        guard !flow.isLocked, !isAsking, let window else { return NSSound.beep() }
        isAsking = true
        let lost = flow.lostName
        let replaced = ImportReplacing(
            name: lost ?? flow.source?.name ?? "", isLost: lost != nil)
        Task {
            let goesOn = await Alerts.confirm(
                "Import “\(url.lastPathComponent)” instead?", detail: replaced.detail,
                action: "Import Instead", undoable: false, in: window)
            isAsking = false
            if goesOn { flow.choose(url) }
        }
    }

    private func importNow() {
        guard flow.canImport else { return }
        flow.importNow()
    }

    // MARK: Following the import

    private func follow() {
        following = Task { [weak self, flow, session] in
            struct Seen: Equatable, Sendable {
                let speech: ImportSpeech
                let isSignedOut: Bool
                let isInert: Bool
            }
            let changes = Observations {
                Seen(
                    speech: ImportSpeech(flow), isSignedOut: session.stage == .signedOut,
                    isInert: session.isInert)
            }
            for await seen in changes {
                guard let self else { return }
                if seen.isSignedOut { return leave() }
                inertBar.show(seen.isInert)
                announce(seen.speech)
            }
        }
    }

    private func announce(_ speech: ImportSpeech) {
        let words = speech.words(after: said)
        let stepChanged = speech.step != said.step
        said = speech
        // Files change while the views do; the keyboard follows once they are there.
        if stepChanged { Task { [weak self] in self?.focusStep() } }
        guard !words.isEmpty, let window, window.isVisible else { return }
        NSAccessibility.post(
            element: window, notification: .announcementRequested,
            userInfo: [
                .announcement: words, .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ])
    }

    /// The keyboard starts in the step's table.
    private func focusStep() {
        guard let window, window.attachedSheet == nil else { return }
        window.contentView?.layoutSubtreeIfNeeded()
        let table: NSTableView? =
            switch flow.step {
            case .accounts: screen.accounts.list.table.table
            case .categories: screen.categories.list.table.table
            case .investments: screen.investments.table.table
            case .file, .review: nil
            }
        window.makeFirstResponder(table?.window === window ? table : nil)
    }

    // MARK: Closing

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard flow.isUnfinished else { return true }
        guard !isAsking else { return false }
        isAsking = true
        let question = ImportClosing(flow)
        Task {
            let closes = await Alerts.confirm(
                question.title, detail: question.detail, action: question.action,
                keep: question.keep, undoable: false, in: sender)
            isAsking = false
            if closes { sender.close() }
        }
        return false
    }

    /// The app's answer to Quit: at once, or when the person has answered.
    static func askBeforeQuitting(
        _ session: AppSession, over main: NSWindow?, reply: @escaping (Bool) -> Void
    ) -> NSApplication.TerminateReply {
        if let shared { return shared.askBeforeQuitting(reply: reply) }
        // The import of a window that was closed ends with the app too.
        guard session.isImporting, let main else {
            return .terminateNow
        }
        ask(ImportClosing(isImporting: true, isLocked: true, quits: true), in: main, reply)
        return .terminateLater
    }

    func askBeforeQuitting(
        reply: @escaping (Bool) -> Void
    ) -> NSApplication.TerminateReply {
        guard flow.isUnfinished || session.isImporting, let window else { return .terminateNow }
        guard !isAsking else { return .terminateCancel }
        isAsking = true
        window.makeKeyAndOrderFront(nil)
        // Also one that was sent from a window closed since.
        let question =
            session.isImporting
            ? ImportClosing(isImporting: true, isLocked: true, quits: true)
            : ImportClosing(flow, quits: true)
        Self.ask(question, in: window) { [weak self] quits in
            self?.isAsking = false
            reply(quits)
        }
        return .terminateLater
    }

    private static func ask(
        _ question: ImportClosing, in window: NSWindow, _ reply: @escaping (Bool) -> Void
    ) {
        Task {
            reply(
                await Alerts.confirm(
                    question.title, detail: question.detail, action: question.action,
                    keep: question.keep, undoable: false, in: window))
        }
    }

    /// Signed out: the window goes, whatever is in it.
    private func leave() {
        guard let window else { return }
        while let sheet = window.attachedSheet { window.endSheet(sheet) }
        window.close()
    }

    func windowWillClose(_ notification: Notification) {
        following?.cancel()
        flow.close()
        screen.forget()
        window?.contentViewController = nil
        if Self.shared === self { Self.shared = nil }
    }
}

/// What VoiceOver is told as an import goes on: the step, what stands in the way, the result.
struct ImportSpeech: Equatable, Sendable {
    var step = ImportStep.file
    private var place = ""
    private var state: [String] = []

    init() {}

    @MainActor init(_ flow: ImportFlow) {
        step = flow.step
        let steps = flow.steps
        let number = (steps.firstIndex(of: flow.step) ?? 0) + 1
        place = "Step \(number) of \(steps.count), \(flow.step.title)"
        if flow.isReading { state.append("Reading the file") }
        if let problem = flow.problem { state.append("\(problem.title). \(problem.advice)") }
        if flow.unknownColumns != nil {
            state.append("Unrecognized CSV layout. Tell Purser which column is which.")
        }
        if flow.isImporting, flow.doubt == nil {
            let count = flow.values.count(flow.countedTransactions, "transaction")
            state.append("Importing \(count)")
        }
        switch flow.doubt {
        case .checking: state.append("The connection dropped. Purser is being asked what it has.")
        case .unknown: state.append("Purser could not say whether the import went in.")
        case .absent: state.append("The import is not in Purser.")
        case nil: break
        }
        switch flow.outcome {
        case .report(let report): state.append("\(report.title). \(report.summary)")
        case .landed: state.append("The import went in.")
        case nil: notices(flow)
        }
    }

    @MainActor private mutating func notices(_ flow: ImportFlow) {
        if let sentence = flow.importRefusal ?? flow.choiceRefusal { state.append(sentence) }
        if let failure = flow.countFailure { state.append(failure.sentence) }
        guard flow.step == .review, !flow.isImporting else { return }
        if flow.isNothingNew {
            state.append("Nothing new in this file. \(flow.nothingNewWords)")
        } else if !flow.isStale, let review = flow.review {
            state.append(review.title)
            state += review.notices.map(\.title)
        }
        state += flow.holds.map { "Decide this before the import: \($0.sentence)" }
    }

    /// What is new since `old`.
    func words(after old: ImportSpeech) -> String {
        let moved = step != old.step
        let news = moved ? state : state.filter { !old.state.contains($0) }
        return ((moved ? [place] : []) + news).joined(separator: ". ")
            .replacingOccurrences(of: "..", with: ".")
    }
}

// MARK: Commands

/// ⌘[ and ⌘] go from step to step, as they do from page to page in a main window.
extension ImportWindowController: CommandHandling {
    func canPerform(_ command: CommandID) -> Bool {
        guard window?.attachedSheet == nil else { return false }
        return switch command {
        case .goBack: flow.canGoBack
        case .goForward: flow.canContinue
        default: false
        }
    }

    func perform(_ command: CommandID) {
        switch command {
        case .goBack: flow.goBack()
        case .goForward: flow.goOn()
        default: break
        }
    }
}

// MARK: Files held over a window

/// A file to import, held over a window.
@MainActor enum ImportDrop {
    /// One file. What is in it is seen when it is read; a folder that is no package is none.
    static func file(_ info: any NSDraggingInfo) -> URL? { file(on: info.draggingPasteboard) }

    /// The same, where nobody asked for a file to import: only what Import… takes by its name.
    static func namedFile(on pasteboard: NSPasteboard) -> URL? {
        file(on: pasteboard).flatMap {
            ["csv", "qif", "quicken"].contains($0.pathExtension.lowercased()) ? $0 : nil
        }
    }

    static func file(on pasteboard: NSPasteboard) -> URL? {
        let found = pasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        guard let urls = found as? [URL], urls.count == 1, let url = urls.first else { return nil }
        let isFolder = try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory
        return isFolder == true && url.pathExtension.lowercased() != "quicken" ? nil : url
    }
}

extension ImportWindowController: NSDraggingDestination {
    func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let takes =
            window?.attachedSheet == nil && !flow.isLocked && ImportDrop.file(sender) != nil
        screen.isDropTarget = takes
        return takes ? .copy : []
    }

    func draggingExited(_ sender: (any NSDraggingInfo)?) { screen.isDropTarget = false }
    func draggingEnded(_ sender: any NSDraggingInfo) { screen.isDropTarget = false }

    func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard let url = ImportDrop.file(sender) else { return false }
        take(url)
        return true
    }
}
