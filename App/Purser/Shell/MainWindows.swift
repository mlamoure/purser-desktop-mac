import AppKit
import PurserKit

/// The main windows: opens them, brings them back after a quit, and closes them while the person
/// is signed out.
@MainActor
final class MainWindows: NSObject, NSWindowRestoration {
    /// The system asks a class to restore a window, not an object.
    private static weak var current: MainWindows?

    private let session: AppSession
    private let preferences: UserDefaults
    private var start: StartPage?
    private(set) var controllers: [MainWindowController] = []
    private var isRestoring = true
    /// The server whose accounts the open windows show.
    private var server: String?
    private var following: Task<Void, Never>?
    private var watching: Task<Void, Never>?
    private var restored: (any NSObjectProtocol)?

    init(session: AppSession, start: StartPage?, preferences: UserDefaults? = nil) {
        self.session = session
        self.start = start
        self.preferences = preferences ?? session.preferences
        super.init()
        Self.current = self
    }

    isolated deinit {
        following?.cancel()
        watching?.cancel()
    }

    /// Shows windows once the system has brought back its own, and follows the sign-in from then.
    func begin(then restoredAll: @escaping @MainActor @Sendable () -> Void = {}) {
        restored = NotificationCenter.default.addObserver(
            forName: NSApplication.didFinishRestoringWindowsNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.follow()
                restoredAll()
            }
        }
    }

    private func follow() {
        guard isRestoring else { return }
        isRestoring = false
        if let restored { NotificationCenter.default.removeObserver(restored) }
        restored = nil
        watching = Task { [session] in
            // The page behind says it in a sentence; what to do about it is in the Connect window.
            let needsUpdate = Observations {
                if case .offline(.version) = session.connect.step { true } else { false }
            }
            for await needsUpdate in needsUpdate where needsUpdate {
                WindowRegistry.showConnect(session)
            }
        }
        following = Task { [weak self, session] in
            var wasOpen: Bool?
            for await isOpen in Observations({ session.isOpen }) {
                guard let self else { return }
                if isOpen == wasOpen { continue }
                wasOpen = isOpen
                if isOpen {
                    reopen()
                } else {
                    closeAll(keeping: Self.keepsWindows(at: session.connect.step))
                }
            }
        }
    }

    /// AppKit saves only what was said to have changed, and scrolling or selecting says nothing.
    func saveAll() {
        for controller in controllers { controller.window?.invalidateRestorableState() }
    }

    // MARK: Opening

    /// The window the person is in, or was in last.
    var front: MainWindowController? {
        NSApp.orderedWindows.lazy.compactMap { $0.windowController as? MainWindowController }.first
            ?? controllers.last
    }

    @discardableResult
    func open(
        _ route: Route, beside other: MainWindowController? = nil, inTab: Bool = false
    ) -> MainWindowController {
        var state = WindowState(route)
        if let other {
            // Beside a window, one like it.
            let like = other.state
            state.folded = like.folded
            state.sidebarWidth = like.sidebarWidth
            state.hidesSidebar = like.hidesSidebar
        }
        let controller = add(state)
        guard let window = controller.window else { return controller }
        if let near = other?.window {
            if inTab {
                near.addTabbedWindow(window, ordered: .above)
            } else {
                window.setFrame(from: other?.frameBeforeFullScreen ?? near.frameDescriptor)
                window.cascadeTopLeft(from: window.cascadeTopLeft(from: .zero))
            }
        } else if !window.setFrameUsingName(MainWindowController.identifier.rawValue) {
            window.center()
        }
        show(controller)
        return controller
    }

    /// A window stays the window that was asked for, also where the person's setting is to open
    /// documents in tabs.
    private func show(_ controller: MainWindowController) {
        guard let window = controller.window else { return }
        let isTab = window.tabGroup.map { $0.windows.count > 1 } ?? false
        if !isTab { window.tabbingMode = .disallowed }
        controller.showWindow(nil)
        window.tabbingMode = .automatic
    }

    private func add(_ state: WindowState) -> MainWindowController {
        let controller = MainWindowController(
            session: session, windows: self, state: state, start: start)
        start = nil
        controllers.append(controller)
        return controller
    }

    func closed(_ controller: MainWindowController) {
        controllers.removeAll { $0 === controller }
    }

    /// The Dock icon was clicked and no window is open.
    func reopenIfNone() {
        if !session.isOpen { return WindowRegistry.showConnect(session) }
        if controllers.isEmpty { open(.overview) }
    }

    // MARK: Signing out and in

    /// The address and the authority: a server that was set up again has other accounts too.
    static func name(of server: ConnectLink?) -> String? {
        server.map {
            [$0.hostLine, $0.fingerprintGroups].compactMap(\.self).joined(separator: " ")
        }
    }

    /// Whether the sign-in ended by itself. A person who signs out, or turns to another server,
    /// leaves nothing of what they looked at.
    static func keepsWindows(at step: ConnectStep) -> Bool {
        switch step {
        case .signIn(let problem): problem != nil
        case .identityChanged: true
        default: false
        }
    }

    func closeAll(keeping isKept: Bool) {
        if !controllers.isEmpty {
            var closed = ClosedWindows(server: server, windows: [])
            var groups: [ObjectIdentifier] = []
            for window in NSApp.orderedWindows.reversed() {
                guard let controller = controllers.first(where: { $0.window === window })
                else { continue }
                closed.windows.append(savedState(controller, &groups))
            }
            // Those that are in the Dock or behind another tab are in no order.
            let ordered = Set(NSApp.orderedWindows.map(ObjectIdentifier.init))
            for controller in controllers {
                guard let window = controller.window, !ordered.contains(ObjectIdentifier(window))
                else { continue }
                closed.windows.insert(savedState(controller, &groups), at: 0)
            }
            if isKept {
                closed.save(to: preferences)
            } else {
                ClosedWindows.forget(in: preferences)
            }
            for controller in controllers {
                guard let window = controller.window else { continue }
                if let sheet = window.attachedSheet { window.endSheet(sheet) }
                // Signed out windows are not for the system to bring back.
                window.isRestorable = false
                window.close()
            }
        }
        WindowRegistry.showConnect(session)
    }

    private func savedState(
        _ controller: MainWindowController, _ groups: inout [ObjectIdentifier]
    ) -> WindowState {
        var state = controller.state
        state.frame = controller.frameBeforeFullScreen ?? controller.window?.frameDescriptor
        state.isFullScreen = controller.frameBeforeFullScreen != nil
        if let group = controller.window?.tabGroup, group.windows.count > 1 {
            let id = ObjectIdentifier(group)
            if !groups.contains(id) { groups.append(id) }
            state.tabGroup = groups.firstIndex(of: id)
            state.tabIndex = group.windows.firstIndex { $0 === controller.window }
        }
        return state
    }

    func reopen() {
        WindowRegistry.closeConnect()
        server = Self.name(of: session.connect.server)
        guard controllers.isEmpty else { return }
        let states = ClosedWindows.take(server: server, from: preferences)
        if start != nil || states.isEmpty {
            open(.overview)
            return
        }
        let windows = states.map { state in
            let controller = add(state)
            if let frame = state.frame { controller.window?.setFrame(from: frame) }
            return (state: state, controller: controller)
        }
        let groups = Dictionary(grouping: windows.filter { $0.state.tabGroup != nil }) {
            $0.state.tabGroup
        }
        for group in groups.values {
            let tabs = group.sorted { ($0.state.tabIndex ?? 0) < ($1.state.tabIndex ?? 0) }
            show(tabs[0].controller)
            for (left, right) in zip(tabs, tabs.dropFirst()) {
                guard let window = right.controller.window else { continue }
                left.controller.window?.addTabbedWindow(window, ordered: .above)
            }
        }
        // Back to front, so that each group shows the tab it showed.
        for (_, controller) in windows { show(controller) }
        for (state, controller) in windows where state.isFullScreen == true {
            // The tabs of a window go with it.
            if controller.window?.styleMask.contains(.fullScreen) == false,
                controller.window?.tabGroup?.selectedWindow ?? controller.window
                    === controller.window
            {
                controller.window?.toggleFullScreen(nil)
            }
        }
    }

    // MARK: After a quit

    static func restoreWindow(
        withIdentifier identifier: NSUserInterfaceItemIdentifier, state: NSCoder,
        completionHandler: @escaping (NSWindow?, (any Error)?) -> Void
    ) {
        // Nobody is signed in, so there is nothing to show in it.
        guard identifier == MainWindowController.identifier, let windows = current,
            windows.session.isOpen
        else { return completionHandler(nil, CocoaError(.userCancelled)) }
        // Its own state follows, in `window(_:didDecodeRestorableState:)`.
        completionHandler(windows.add(WindowState(.overview)).window, nil)
    }
}

extension UndoableWrite {
    /// Forgets the steps of every main window. An import cannot be taken back, and nor can what was
    /// changed before it: its rows may stand on those changes.
    static func clearEveryWindow() {
        for window in NSApp.windows where window.windowController is MainWindowController {
            clear(in: window)
        }
    }
}
