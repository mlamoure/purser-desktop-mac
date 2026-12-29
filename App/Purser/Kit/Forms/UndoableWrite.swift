import AppKit
import PurserKit

/// A change on the server that ⌘Z takes back.
///
/// **No page makes one.** It waits here for the server's own undo; until then Edit › Undo is about
/// typing only (DESIGN.md §6), and `SavedChangesTests` fails when a page offers a step. Pages send
/// every change with `UndoableWrite.irreversibly`.
///
///     try await UndoableWrite(name: "Change Category") {
///         try await purser.setCategory(row, new)
///     } reverse: {
///         try await purser.setCategory(row, old)
///     }.perform(in: window)
@MainActor
struct UndoableWrite {
    /// As the menu says it after "Undo": "Change Category".
    let name: String
    let run: () async throws -> Void
    let reverse: () async throws -> Void
    /// Says that a step was refused, and why.
    var report: (any Error, String, NSWindow) -> Void = { Alerts.show($0, title: $1, in: $2) }

    init(
        name: String, run: @escaping () async throws -> Void,
        reverse: @escaping () async throws -> Void
    ) {
        self.name = name
        self.run = run
        self.reverse = reverse
    }

    /// Makes the change and offers Undo for it. A change the server refuses throws and offers none.
    func perform(in window: NSWindow) async throws {
        guard let manager = window.undoManager else { return try await run() }
        let queue = WriteQueue.of(manager)
        let signOuts = queue.signOuts
        try await queue.run(run)
        // The person signed out while it was being sent.
        guard queue.signOuts == signOuts else { return }
        UndoStep(self, manager: manager, queue: queue, window: window).offer()
    }

    /// Makes a change that ⌘Z does not take back, after those the window is still sending. The
    /// steps before it go too: reversing them now could undo a part of this one.
    static func irreversibly(in window: NSWindow, _ run: @escaping () async throws -> Void)
        async throws
    {
        guard let manager = window.undoManager else { return try await run() }
        try await WriteQueue.of(manager).run(run)
        manager.removeAllActions()
    }

    /// Forgets every step. A change that is still being sent offers its own when it is answered.
    static func clear(in window: NSWindow) { window.undoManager?.removeAllActions() }

    /// Empties the field that has the keyboard when it holds one of `secrets`, which then does not
    /// come back with ⌘Z. A field keeps its typing in steps of its own, and SwiftUI adds one when it
    /// empties a field that is being typed in, so this comes before the view hears of it.
    static func forgetTyping(of secrets: [String], in window: NSWindow) {
        guard let editor = window.firstResponder as? NSTextView, !editor.string.isEmpty,
            secrets.contains(editor.string)
        else { return }
        editor.breakUndoCoalescing()
        editor.string = ""
        editor.undoManager?.removeAllActions()
    }

    /// Forgets every step for the next person, also those of changes that are still being sent.
    static func signOut(in window: NSWindow) {
        guard let manager = window.undoManager else { return }
        WriteQueue.of(manager).signOuts += 1
        manager.removeAllActions()
    }
}

/// One change on a window's undo stack, or its redo stack.
@MainActor
private final class UndoStep {
    private let write: UndoableWrite
    private let queue: WriteQueue
    private weak var manager: UndoManager?
    private weak var window: NSWindow?
    /// The server refused to go one way, so there is nothing to go back to.
    private var isDropped = false

    init(_ write: UndoableWrite, manager: UndoManager, queue: WriteQueue, window: NSWindow) {
        self.write = write
        self.manager = manager
        self.queue = queue
        self.window = window
    }

    func offer() {
        guard let manager else { return }
        // Two changes finished in one pass of the event loop are still two steps.
        let groupsByEvent = manager.groupsByEvent
        manager.groupsByEvent = false
        manager.beginUndoGrouping()
        register(undoes: true)
        manager.endUndoGrouping()
        manager.groupsByEvent = groupsByEvent
    }

    private func register(undoes: Bool) {
        manager?.registerUndo(withTarget: self) { [self] _ in go(back: undoes) }
        manager?.setActionName(write.name)
    }

    /// The manager must hear of the step the other way before this returns, and the server answers
    /// later. A refusal takes that step away again.
    private func go(back: Bool) {
        register(undoes: !back)
        let signOuts = queue.signOuts
        Task {
            do {
                try await queue.run { [self] in
                    if !isDropped { try await (back ? write.reverse : write.run)() }
                }
            } catch {
                isDropped = true
                manager?.removeAllActions(withTarget: self)
                guard let window, !(error is CancellationError), queue.signOuts == signOuts
                else { return }
                write.report(
                    error, "“\(write.name)” was not \(back ? "undone" : "redone").", window)
            }
        }
    }
}

/// The changes of one window, one after another: ⌘Z pressed twice sends the second reverse once the
/// first is answered.
@MainActor
private final class WriteQueue {
    private static let queues = NSMapTable<UndoManager, WriteQueue>.weakToStrongObjects()

    static func of(_ manager: UndoManager) -> WriteQueue {
        if let queue = queues.object(forKey: manager) { return queue }
        let queue = WriteQueue()
        queues.setObject(queue, forKey: manager)
        return queue
    }

    /// How often a person signed out.
    var signOuts = 0
    private var last: Task<Void, any Error>?

    func run(_ work: @escaping () async throws -> Void) async throws {
        let before = last
        let task = Task {
            _ = await before?.result
            try await work()
        }
        last = task
        try await task.value
    }
}
