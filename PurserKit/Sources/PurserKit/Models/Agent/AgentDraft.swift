import Foundation
import Observation

/// A question or a change being written. It outlives the popover or the pane it is written in, so
/// closing one never costs the person their words; sending it does.
@MainActor @Observable public final class AgentDraft {
    /// What it is about: 20 items at most. A follow-up has none of its own.
    public private(set) var items: [AgentAnchor] = []
    /// Nil until the person chooses: a follow-up is then of the last message's kind.
    public var mode: AgentMode?
    public var text = ""
    public private(set) var isSending = false
    public private(set) var problem: ErrorWords?
    /// The request it follows up.
    public let thread: String?

    public init(followUp thread: String? = nil) { self.thread = thread }

    public var hasWords: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// As the server counts them.
    public var length: Int { text.unicodeScalars.count }

    public var canSend: Bool {
        hasWords && length <= AgentLimits.text && (thread != nil || !items.isEmpty) && !isSending
    }

    /// A question that was begun and not sent, which more items can join.
    public var isOpen: Bool { thread == nil && !items.isEmpty && !isSending }

    /// Asks about the selection. Words that were kept stay. Items that were picked for them stay
    /// too, when the selection is among them.
    public func begin(_ mode: AgentMode, about selection: [AgentAnchor]) {
        if isSending { return }
        self.mode = mode
        problem = nil
        if hasWords, !items.isEmpty, selection.allSatisfy(items.contains) { return }
        items = []
        add(selection)
    }

    public func add(_ more: [AgentAnchor]) {
        for item in more where !items.contains(item) && items.count < AgentLimits.items {
            items.append(item)
        }
    }

    /// Whether adding these would add anything.
    public func hasRoom(for more: [AgentAnchor]) -> Bool {
        items.count < AgentLimits.items && !more.allSatisfy(items.contains)
    }

    public func remove(_ item: AgentAnchor) { items.removeAll { $0 == item } }

    /// Fills in words for the person to send: a starting question takes the place of what is there.
    public func fill(_ words: String) { text = words }

    /// Fills in the change an answer suggests, after words the person has already written.
    public func suggest(_ change: String) {
        mode = .change
        if text.contains(change) { return }
        text = hasWords ? "\(text)\n\(change)" : change
    }

    /// Cancel. Words are kept; without any there is nothing to come back to.
    public func cancel() {
        if !hasWords, !isSending { clear() }
    }

    private func clear() {
        items = []
        mode = nil
        text = ""
        problem = nil
    }

    /// Sends it and is empty again. When that fails it stays as it was and says why.
    /// - Returns: the request, or nil when it was not sent.
    public func send(with store: AgentStore, _ mode: AgentMode, on route: Route) async -> String? {
        guard canSend else { return nil }
        isSending = true
        problem = nil
        defer { isSending = false }
        do {
            let sent: String
            if let thread {
                try await store.reply(to: thread, mode, text)
                sent = thread
            } else {
                sent = try await store.ask(mode, text, about: items, on: route).id
            }
            clear()
            return sent
        } catch is CancellationError {
        } catch {
            problem = ErrorWords(error)
        }
        return nil
    }
}
