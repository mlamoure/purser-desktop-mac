import AppKit
import PurserKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let options = LaunchOptions.current
    private lazy var session = AppSession(options: options) { NSWorkspace.shared.open($0) }
    private lazy var windows = MainWindows(
        session: session, start: options.start.flatMap(StartPage.init))
    private lazy var settings = SettingsWindowController(session: session)
    /// A file to import that waits for a sign-in.
    private var waitingFile: Task<Void, Never>?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Every window comes back after a quit (DESIGN.md §4), whatever other apps do.
        UserDefaults.standard.set(true, forKey: "NSQuitAlwaysKeepsWindows")
        // macOS 26 gives its own commands icons, and macOS 27 hides them. Our menus have none.
        UserDefaults.standard.register(defaults: ["NSMenuEnableActionImages": false])
        CommandCenter.shared.app = self
        SettingsRegistry.open = { [weak self] in self?.settings.show(pane: $0, row: $1) }
        MainMenu.install()
        KeyboardSight.install()
        NSApp.registerServicesMenuSendTypes(KitTableView.sentTypes, returnTypes: [])
        SharedFile.removeAll()
        switch options.appearance {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
        session.start()
        // Before the system asks for its windows back.
        windows.begin { [weak self] in
            // Making the window makes its panes, which only a quit with it open needs so early.
            if let self, SettingsPlace.read(from: session.preferences) != nil { _ = settings }
        }
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    func applicationShouldHandleReopen(
        _ sender: NSApplication, hasVisibleWindows: Bool
    ) -> Bool {
        // Windows in the Dock are the system's to bring back.
        if !hasVisibleWindows, windows.controllers.isEmpty {
            windows.reopenIfNone()
            return false
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) { SharedFile.removeAll() }

    func applicationDidResignActive(_ notification: Notification) { windows.saveAll() }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        windows.saveAll()
        return ImportWindowController.askBeforeQuitting(session, over: windows.front?.window) {
            sender.reply(toApplicationShouldTerminate: $0)
        }
    }

    /// `purser://connect` links, and files dropped on the Dock icon.
    func application(_ application: NSApplication, open urls: [URL]) {
        if let file = urls.first(where: \.isFileURL) { return importOnceSignedIn(file) }
        guard let link = urls.first(where: { $0.scheme == "purser" }) else { return }
        ConnectWindowController.open(link: link, session: session)
        // At launch the windows are still on their way.
        if NSRunningApplication.current.isFinishedLaunching { windows.reopenIfNone() }
    }
}

extension AppDelegate {
    /// A file that starts the app comes before the app has signed in, and one that is dropped while
    /// nobody is signed in waits until somebody is and the main window is open. A second file takes
    /// the place of the first.
    func importOnceSignedIn(_ file: URL) {
        waitingFile?.cancel()
        waitingFile = Task { [session] in
            var hasAsked = false
            for await (stage, isOpen) in Observations({ (session.stage, session.isOpen) }) {
                if Task.isCancelled { return }
                if stage == .signedIn, isOpen {
                    return ImportWindowController.open(file, session: session)
                }
                if stage == .signedOut, !hasAsked {
                    hasAsked = true
                    WindowRegistry.showConnect(session)
                }
            }
        }
    }

    /// A page, in the main window that is or was last in front.
    func show(_ route: Route) {
        // From the Import window during a setup: the steps come first.
        guard session.isOpen else { return WindowRegistry.showConnect(session) }
        let window = windows.front ?? windows.open(route)
        window.go(route)
        window.window?.makeKeyAndOrderFront(nil)
    }

    /// Settings, at the pane with this ID.
    func showSettings(pane: String) {
        if isSignedIn { settings.show(pane: pane) }
    }
}

extension AppDelegate: CommandHandling {
    /// A setup that is not done comes before everything that needs the server.
    private var isSignedIn: Bool { session.stage == .signedIn && session.isOpen }

    func canPerform(_ command: CommandID) -> Bool {
        switch command {
        case _ where HelpCommands.canPerform(command): true
        case .connectToServer: true
        case .settings: isSignedIn
        // Also while the server is away: the sign-in on this Mac can still be ended.
        case .signOut:
            WindowRegistry.signOut != nil && session.connect.server != nil
                && session.stage != .signedOut
        case .importFile: WindowRegistry.showImport != nil && isSignedIn
        case .newWindow, .newTab: session.isOpen
        // From another window, Settings for example, or with none open.
        default: command.page != nil && session.isOpen
        }
    }

    func commandStatus(_ command: CommandID) -> CommandStatus? {
        guard !canPerform(command) else { return nil }
        let reason = HelpCommands.reason(command, isSignedIn: isSignedIn)
        return reason.map { CommandStatus(reason: $0) }
    }

    func perform(_ command: CommandID) {
        if HelpCommands.perform(command, session) { return }
        switch command {
        case .connectToServer: WindowRegistry.showConnect(session)
        case .settings: settings.showWindow(nil)
        case .signOut: WindowRegistry.signOut?(session, NSApp.keyWindow)
        case .importFile: WindowRegistry.showImport?(session)
        case .newWindow, .newTab:
            let front = windows.front
            windows.open(front?.route ?? .overview, beside: front, inTab: command == .newTab)
        default:
            if let route = command.page { show(route) }
        }
    }
}
