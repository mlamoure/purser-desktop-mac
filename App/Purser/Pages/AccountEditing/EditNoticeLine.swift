import PurserKit
import SwiftUI

/// What the last change of a page's rows came to, until the next one.
@MainActor @Observable final class EditNotes {
    fileprivate(set) var notice: EditNotice?
    fileprivate(set) var isUndoing = false
    /// Takes the change back. The page's editing has it, which says why it failed.
    @ObservationIgnored fileprivate var undo: () -> Void = {}

    func forget() { notice = nil }
}

/// That line, above the rows. The web's register has the same words, with the same Undo.
struct EditNoticeLine: View {
    let notes: EditNotes

    var body: some View {
        if let notice = notes.notice {
            HStack(spacing: 8) {
                Text(notice.words).textSelection(.enabled).help(notice.help ?? "")
                    .accessibilityHint(notice.help ?? "")
                if let undo = notice.undo {
                    Button(undo.title) { notes.undo() }
                        .controlSize(.small)
                        .disabled(notes.isUndoing)
                        .accessibilityLabel(undo.spoken ?? undo.title)
                        .accessibilityIdentifier("edit.undo")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("edit.notice")
        }
    }
}

extension AccountEditing {
    /// Says what a change came to. Nil leaves what is said.
    func note(_ notice: EditNotice?, announces: Bool = true) {
        guard let notice else { return }
        notes.notice = notice
        notes.undo = { [weak self] in self?.undoNoted() }
        if announces { AccessibilityNotification.Announcement(notice.words).post() }
    }

    /// Takes back the change that the line is about.
    func undoNoted() {
        guard let undo = notes.notice?.undo else { return }
        run("The change was not undone.", once: "undo") { [weak self] in
            self?.notes.isUndoing = true
            defer { self?.notes.isUndoing = false }
            // The line goes with it, and the keyboard with the button.
            try await self?.write { try await undo() }
            guard let self, let window else { return }
            window.makeFirstResponder(table.table)
        }
    }
}
