import AppKit
import PurserKit
import Testing

/// Undo against a stand-in for the server. The window is never shown.
@MainActor @Suite struct UndoableWriteTests {
    private final class Server {
        var category = "Groceries"
        var calls: [String] = []
        var refusesUndo = false
        var refusals = 0
        var reports: [String] = []
    }

    private struct Refusal: LocalizedError {
        var errorDescription: String? { "the transaction is matched" }
    }

    private let server = Server()
    private let window = NSWindow(
        contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)

    private var undo: UndoManager { window.undoManager! }

    private func change(to new: String, name: String = "Change Category") async throws {
        let (server, old) = (server, server.category)
        var write = UndoableWrite(name: name) {
            server.calls.append(new)
            server.category = new
        } reverse: {
            if server.refusesUndo {
                server.refusals += 1
                throw Refusal()
            }
            server.calls.append(old)
            server.category = old
        }
        // No alert: these tests run on a person's desktop.
        write.report = { error, title, _ in
            server.reports.append("\(title) \(ErrorWords(error).sentence)")
        }
        try await write.perform(in: window)
    }

    private func wait(until condition: () -> Bool) async throws {
        try #require(await happens(condition))
    }

    @Test func aChangeIsUndoneAndRedoneByName() async throws {
        try await change(to: "Dining")
        #expect(undo.undoActionName == "Change Category")
        undo.undo()
        try await wait { server.category == "Groceries" }
        #expect(!undo.canUndo && undo.redoActionName == "Change Category")
        undo.redo()
        try await wait { server.category == "Dining" }
        #expect(undo.canUndo && !undo.canRedo)
    }

    @Test func eachChangeIsAStepAndTheyReverseInOrder() async throws {
        try await change(to: "Dining", name: "First")
        try await change(to: "Rent", name: "Second")
        #expect(undo.undoActionName == "Second")
        undo.undo()
        #expect(undo.undoActionName == "First")
        undo.undo()
        try await wait { server.calls.count == 4 }
        #expect(server.calls == ["Dining", "Rent", "Dining", "Groceries"])
        #expect(!undo.canUndo)
    }

    @Test func aRefusedReverseSaysWhyAndIsDropped() async throws {
        try await change(to: "Dining", name: "First")
        try await change(to: "Rent", name: "Second")
        server.refusesUndo = true
        undo.undo()
        try await wait { !undo.canRedo }
        #expect(server.category == "Rent")
        #expect(server.reports == ["“Second” was not undone. The transaction is matched."])
        // The step before it is still there.
        #expect(undo.undoActionName == "First")
    }

    /// Makes a change, and does something else while it is being sent.
    private func change(whileSent act: () -> Void) async throws {
        var (goesOn, isSent) = (false, false)
        let write = Task {
            try await UndoableWrite(name: "Change") {
                isSent = true
                while !goesOn { try await Task.sleep(for: .milliseconds(5)) }
            } reverse: {
            }.perform(in: window)
        }
        try await wait { isSent }
        act()
        goesOn = true
        try await write.value
    }

    @Test func aChangeAnsweredAfterSigningOutOffersNoUndo() async throws {
        try await change { UndoableWrite.signOut(in: window) }
        #expect(!undo.canUndo)
        // The next person's changes are steps again.
        try await change(to: "Dining")
        #expect(undo.canUndo)
    }

    /// Only signing out forgets what is still being sent.
    @Test func aChangeAnsweredAfterAClearKeepsItsUndo() async throws {
        try await change(to: "Dining", name: "Before")
        try await change { UndoableWrite.clear(in: window) }
        #expect(undo.undoActionName == "Change")
        undo.undo()
        #expect(!undo.canUndo, "the step before the clear is gone")
    }

    @Test func aReverseRefusedAfterAClearIsReported() async throws {
        try await change(to: "Dining")
        server.refusesUndo = true
        undo.undo()
        UndoableWrite.clear(in: window)
        try await wait { server.reports.count == 1 }
    }

    @Test func aReverseRefusedAfterSigningOutIsNotReported() async throws {
        try await change(to: "Dining")
        server.refusesUndo = true
        undo.undo()
        UndoableWrite.signOut(in: window)
        try await wait { server.refusals == 1 }
        try await Task.sleep(for: .milliseconds(50))
        try await change(to: "Rent")
        #expect(server.reports.isEmpty && undo.undoActionName == "Change Category")
    }

    @Test func aRefusedChangeOffersNoUndo() async throws {
        await #expect(throws: Refusal.self) {
            try await UndoableWrite(name: "Change") {
                throw Refusal()
            } reverse: {
            }.perform(in: window)
        }
        #expect(!undo.canUndo)
    }

    @Test func whatCannotBeReversedClearsTheStack() async throws {
        try await change(to: "Dining")
        await #expect(throws: Refusal.self) {
            try await UndoableWrite.irreversibly(in: window) { throw Refusal() }
        }
        #expect(undo.canUndo)
        try await UndoableWrite.irreversibly(in: window) {}
        #expect(!undo.canUndo)
        try await change(to: "Rent")
        UndoableWrite.clear(in: window)
        #expect(!undo.canUndo)
    }
}
