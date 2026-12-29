import AppKit
import Testing

@MainActor @Suite struct CommandCenterTests {
    private final class Handler: NSView, CommandChecking {
        var able: Set<CommandID> = []
        var titles: [CommandID: String] = [:]
        var performed: [CommandID] = []
        override var acceptsFirstResponder: Bool { true }
        func canPerform(_ command: CommandID) -> Bool { able.contains(command) }
        func commandTitle(_ command: CommandID) -> String? { titles[command] }
        func perform(_ command: CommandID) { performed.append(command) }
        func isOn(_ command: CommandID) -> Bool { true }
    }

    private let center = CommandCenter()
    private let outer = Handler(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
    private let inner = Handler(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
    private let app = Handler()
    private let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.titled],
        backing: .buffered, defer: true)

    init() {
        window.isReleasedWhenClosed = false
        window.contentView = outer
        outer.addSubview(inner)
        center.app = app
        window.makeFirstResponder(inner)
    }

    @Test func theFirstThatCanPerformsIt() {
        outer.able = [.category, .split]
        app.able = [.category, .copyLogs]
        inner.able = [.split]
        for id in [CommandID.split, .category, .copyLogs, .goTo] {
            center.perform(id, from: window)
        }
        #expect(inner.performed == [.split])
        #expect(outer.performed == [.category])
        #expect(app.performed == [.copyLogs])
        #expect(!center.canPerform(.goTo, from: window))
        // With no window at all there is still the app.
        #expect(center.canPerform(.copyLogs, from: nil))
        #expect(!center.canPerform(.split, from: nil))
    }

    @Test func aTitleComesFromWhoeverPerformsIt() {
        inner.titles = [.toggleSidebar: "Not Mine"]
        outer.able = [.toggleSidebar]
        outer.titles = [.toggleSidebar: "Show Sidebar", .hideAccount: "Unhide Account"]
        #expect(center.title(of: .toggleSidebar, from: window) == "Show Sidebar")
        #expect(center.title(of: .hideAccount, from: window) == "Unhide Account")
        #expect(center.title(of: .category, from: window) == "Category…")
    }

    @Test func deleteIsAboutTheTextWhileTextIsEdited() throws {
        outer.able = [.delete]
        #expect(center.canPerform(.delete, from: window))
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 50, height: 20))
        text.string = "groceries"
        inner.addSubview(text)
        window.makeFirstResponder(text)
        text.setSelectedRange(NSRange(location: 0, length: 0))
        #expect(!center.canPerform(.delete, from: window))
        text.setSelectedRange(NSRange(location: 0, length: 3))
        #expect(center.canPerform(.delete, from: window))
        center.perform(.delete, from: window)
        #expect(text.string == "ceries" && outer.performed.isEmpty)
    }

    @Test func aSheetKeepsCommandsFromWhatIsUnderIt() {
        outer.able = [.category]
        let sheet = NSWindow(
            contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        sheet.isReleasedWhenClosed = false
        app.able = [.copyLogs]
        #expect(!center.canPerform(.category, from: sheet))
        #expect(center.canPerform(.copyLogs, from: sheet))
    }
}
