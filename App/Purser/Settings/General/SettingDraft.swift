import PurserKit
import SwiftUI

/// What is typed in a setting's field, beside the value that applies.
@MainActor @Observable final class SettingDraft {
    static let changedMeanwhile =
        "This list was changed while you were editing it, so your edit was not saved."

    var text = ""
    /// Why the last edit was not sent, or was refused.
    var problem: String? { dropped ?? write.problem }
    var isSending: Bool { write.isSending }

    private var dropped: String?
    private let write = SettingWrite()
    @ObservationIgnored private var isList = false
    @ObservationIgnored private var value = ""
    /// The edit sent last, until the setting has another value.
    @ObservationIgnored private var sent: String?

    /// A list is sent whole: an edit of an older one would bring back what was removed since.
    func start(_ value: String, isList: Bool = false) {
        self.isList = isList
        self.value = value
        text = value
    }

    /// The setting has another value now: this field's own, or a change made elsewhere.
    func applies(_ new: String, isFocused: Bool) {
        let typed = Self.trim(text)
        let isUntouched = typed == value
        let isOwn = typed == sent && (write.isSending || write.problem == nil)
        value = new
        sent = nil
        if isUntouched || isOwn || typed == new {
            text = new
        } else if isList {
            text = new
            write.clear()
            dropped = Self.changedMeanwhile
            AccessibilityNotification.Announcement(Self.changedMeanwhile).post()
        } else if !isFocused && write.problem == nil {
            text = new
        }
    }

    /// Sends what is typed, if it is new. Return sends a refused one again; leaving the field does
    /// not.
    func commit(again: Bool, _ apply: @escaping (String) async throws -> Void) {
        let typed = Self.trim(text)
        guard typed != value else {
            text = value
            sent = nil
            if again { dropped = nil }
            return write.clear()
        }
        if typed == sent, !again || write.isSending { return }
        sent = typed
        dropped = nil
        write.send { [weak self] in
            do { try await apply(typed) } catch is CancellationError {
                self?.takeBack(typed)
                throw CancellationError()
            }
        }
    }

    /// The person was asked about the edit and said no, so what applies comes back.
    private func takeBack(_ typed: String) {
        guard sent == typed else { return }
        sent = nil
        if Self.trim(text) == typed { text = value }
    }

    /// Escape: back to the value that applies. False when there is nothing to take back.
    func revert() -> Bool {
        guard text != value || problem != nil else { return false }
        text = value
        sent = nil
        dropped = nil
        write.clear()
        return true
    }

    private static func trim(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
