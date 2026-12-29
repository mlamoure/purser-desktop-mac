import AppKit
import PurserKit

/// The Settings window (⌘,): a pane per section across its toolbar, the last one remembered.
///
/// The system does not restore it, because its panes show secrets and the system would write what
/// they hold to disk. The app remembers where it was open, and opens it there after a quit.
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let session: AppSession
    private let tabs = SettingsTabs()
    let inertBar = InertTitlebarBar()
    private var shown: [String] = []
    private var following: Task<Void, Never>?
    /// Where it was open when the app quit, until it is there again.
    private var place: SettingsPlace?
    private var watching: (any NSObjectProtocol)?
    private var isQuitting = false

    init(session: AppSession) {
        self.session = session
        place = SettingsPlace.read(from: session.preferences)
        let window = NSWindow(contentViewController: tabs)
        super.init(window: window)
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.setAccessibilityIdentifier("settings")
        // Tables and combo boxes come into a pane when their reads answer, and Tab goes to them too.
        window.autorecalculatesKeyViewLoop = true
        window.addTitlebarAccessoryViewController(inertBar)
        inertBar.show(session.isInert)
        window.center()
        window.delegate = self
        NotificationCenter.default.addObserver(
            self, selector: #selector(willQuit), name: NSApplication.willTerminateNotification,
            object: nil)
        following = Task { [weak self, session] in
            struct Seen: Equatable, Sendable {
                let isSignedIn: Bool
                let isAdministrator: Bool
                let isSomebody: Bool
                let isInert: Bool
            }
            let changes = Observations {
                Seen(
                    isSignedIn: session.stage == .signedIn,
                    isAdministrator: session.person?.isAdministrator == true,
                    isSomebody: session.person != nil, isInert: session.isInert)
            }
            for await seen in changes {
                self?.inertBar.show(seen.isInert)
                self?.update(seen.isSignedIn, seen.isAdministrator)
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    isolated deinit {
        following?.cancel()
        if let watching { NotificationCenter.default.removeObserver(watching) }
    }

    override func showWindow(_ sender: Any?) {
        place = nil
        fill()
        super.showWindow(sender)
        remember(isInFront: true)
    }

    // MARK: After a quit

    /// Opens it where it was, once there is somebody whose settings it can show.
    private func reopen() {
        guard let place, let window else { return }
        self.place = nil
        fill()
        window.setFrameTopLeftPoint(place.topLeft)
        // The display it was on may be gone.
        if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(window.frame) }) {
            window.center()
        }
        let main = NSApp?.mainWindow
        if place.isInFront || main == nil {
            window.makeKeyAndOrderFront(nil)
        } else {
            window.order(.below, relativeTo: main?.windowNumber ?? 0)
        }
        remember(isInFront: place.isInFront)
    }

    private func remember(isInFront: Bool) {
        guard let window else { return }
        let topLeft = NSPoint(x: window.frame.minX, y: window.frame.maxY)
        SettingsPlace(topLeft: topLeft, isInFront: isInFront).write(to: session.preferences)
        guard watching == nil else { return }
        watching = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeMainNotification, object: nil, queue: .main
        ) { [weak self] note in
            let front = (note.object as? NSWindow).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                guard let self, let window = self.window, self.watching != nil else { return }
                self.remember(isInFront: front == ObjectIdentifier(window))
            }
        }
    }

    func windowDidMove(_ notification: Notification) {
        // Before it is shown it is only being put in its place.
        if watching != nil { remember(isInFront: window?.isMainWindow == true) }
    }

    @objc private func willQuit() { isQuitting = true }

    func windowWillClose(_ notification: Notification) {
        // macOS closes every window as the app quits. The person did not.
        if isQuitting { return }
        if let watching { NotificationCenter.default.removeObserver(watching) }
        watching = nil
        // While the app signs in at launch it is closed too, and still to be opened.
        if place == nil { SettingsPlace.forget(in: session.preferences) }
    }

    /// Opens it at one pane, and there at one row by the id the server knows it by.
    func show(pane id: String, row: String? = nil) {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        select(pane: id, row: row)
    }

    func select(pane id: String, row: String?) {
        guard let pane = tabs.select(id) as? SettingsPaneController, let row else { return }
        pane.landing?.land(on: row)
    }

    func fill() {
        update(session.stage == .signedIn, session.person?.isAdministrator == true)
    }

    func update(_ isSignedIn: Bool, _ isAdministrator: Bool) {
        // A pane shows one server's settings to one person.
        guard isSignedIn else {
            if session.stage == .signedOut {
                place = nil
                SettingsPlace.forget(in: session.preferences)
            }
            window?.endEverySheet()
            window?.close()
            shown = []
            tabs.show([], session)
            return
        }
        let panes = SettingsRegistry.panes(forAdministrator: isAdministrator)
        if panes.map(\.id) != shown {
            shown = panes.map(\.id)
            tabs.show(panes, session)
        }
        // Which panes there are is only certain then.
        if session.person != nil { reopen() }
    }
}

/// Find… works also while nothing in the pane has the keyboard, as when it opens. Every other command
/// of a pane is about what has the keyboard there.
extension SettingsWindowController: CommandHandling {
    private var pane: (any CommandHandling)? {
        tabs.tabViewItems.indices.contains(tabs.selectedTabViewItemIndex)
            ? tabs.tabViewItems[tabs.selectedTabViewItemIndex].viewController
                as? any CommandHandling : nil
    }

    func canPerform(_ command: CommandID) -> Bool {
        command == .find && pane?.canPerform(command) == true
    }

    func perform(_ command: CommandID) { if canPerform(command) { pane?.perform(command) } }
}

/// Where the Settings window is while it is open.
struct SettingsPlace: Codable, Equatable {
    var topLeft: NSPoint
    var isInFront: Bool

    private static let key = "SettingsPlace"

    /// Nil also where the system was asked to bring back no window.
    static func read(from preferences: UserDefaults) -> SettingsPlace? {
        if UserDefaults.standard.bool(forKey: "ApplePersistenceIgnoreState") { return nil }
        return preferences.data(forKey: key).flatMap {
            try? JSONDecoder().decode(Self.self, from: $0)
        }
    }

    func write(to preferences: UserDefaults) {
        preferences.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }

    static func forget(in preferences: UserDefaults) { preferences.removeObject(forKey: key) }
}

private final class SettingsTabs: NSTabViewController {
    private static let key = "SettingsPane"
    private var isFilling = false
    private var preferences = UserDefaults.standard

    override func viewDidLoad() {
        super.viewDidLoad()
        tabStyle = .toolbar
        // The window is named after its pane.
        canPropagateSelectedChildViewControllerTitle = true
    }

    func show(_ panes: [SettingsPane], _ session: AppSession) {
        isFilling = true
        defer { isFilling = false }
        preferences = session.preferences
        let last = preferences.string(forKey: Self.key)
        // With its tabs in a toolbar, the controller throws when they are all set at once.
        for item in tabViewItems { removeTabViewItem(item) }
        for pane in panes {
            let controller = pane.make?(session) ?? SettingsPlaceholder()
            controller.title = pane.title
            let item = NSTabViewItem(viewController: controller)
            item.identifier = pane.id
            item.label = pane.title
            item.image = NSImage(
                systemSymbolName: pane.symbol, accessibilityDescription: pane.title)
            addTabViewItem(item)
        }
        if !panes.isEmpty {
            selectedTabViewItemIndex = panes.firstIndex { $0.id == last } ?? 0
        }
    }

    @discardableResult func select(_ id: String) -> NSViewController? {
        guard let place = tabViewItems.firstIndex(where: { $0.identifier as? String == id })
        else { return nil }
        selectedTabViewItemIndex = place
        return tabViewItems[place].viewController
    }

    override func tabView(_ tabView: NSTabView, didSelect item: NSTabViewItem?) {
        super.tabView(tabView, didSelect: item)
        view.window?.recalculateKeyViewLoop()
        if !isFilling, let id = item?.identifier as? String {
            preferences.set(id, forKey: Self.key)
        }
    }
}

private final class SettingsPlaceholder: NSViewController {
    override func loadView() {
        view = MessageView("This pane is not built yet.")
        preferredContentSize = NSSize(width: 720, height: 320)
    }
}

extension NSWindow {
    /// Ends the sheets on the window, the innermost first, and lets go of what was typed in them.
    /// The window itself is kept for the next person who signs in.
    func endEverySheet() {
        var sheets: [NSWindow] = []
        while let sheet = (sheets.last ?? self).attachedSheet { sheets.append(sheet) }
        for sheet in sheets.reversed() {
            sheet.sheetParent?.endSheet(sheet, returnCode: .cancel)
            // At once: the window closes next.
            sheet.orderOut(nil)
            UndoableWrite.signOut(in: sheet)
            // SwiftUI's own, with its state. An alert has none, and what is in a save panel is the
            // system's.
            if !(sheet is NSSavePanel), sheet.contentViewController != nil {
                sheet.contentViewController = nil
            }
        }
        UndoableWrite.signOut(in: self)
    }
}
