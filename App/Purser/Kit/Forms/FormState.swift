import PurserKit
import SwiftUI

/// What is wrong in a form, field by field, and whether it is being saved.
@MainActor @Observable
final class FormState {
    /// What is typed and cannot be saved.
    private var typed: [String: String] = [:]
    /// The fields whose typed problem shows: those the person has left, or all once they saved.
    private var left: Set<String> = []
    /// What the server said about a field.
    private var refused: [String: String] = [:]
    /// What went wrong with no field to blame.
    private(set) var failure: ErrorWords?
    private(set) var isSaving = false

    var hasTypedProblem: Bool { !typed.isEmpty }

    func problem(in field: String) -> String? {
        refused[field] ?? (left.contains(field) ? typed[field] : nil)
    }

    /// The person changed a field: what the server said about it is over.
    func changed(_ field: String, problem: String?) {
        refused[field] = nil
        typed[field] = problem
        // No complaint about a text that is still being typed again.
        if problem == nil { left.remove(field) }
    }

    func leave(_ field: String) { left.insert(field) }

    func remove(_ field: String) {
        typed[field] = nil
        refused[field] = nil
        left.remove(field)
    }

    /// False when something typed cannot be saved; its field now says so.
    func begin() -> Bool {
        refused = [:]
        failure = nil
        left.formUnion(typed.keys)
        guard typed.isEmpty, !isSaving else { return false }
        isSaving = true
        return true
    }

    func finish() { isSaving = false }

    /// Puts the reason by its field when `field` knows it, else in the form. Returns what to say.
    func fail(_ error: any Error, field: String?) -> String {
        isSaving = false
        let words = ErrorWords(error)
        if let field = (error as? FieldProblem)?.field ?? field {
            refused[field] = words.sentence
        } else {
            failure = words
        }
        return words.sentence
    }
}

extension View {
    /// Tells VoiceOver these words when they come up and when they change, wherever it is: the reason
    /// for a refusal shows beside what was pressed. A `FormSheet` does this for its own save.
    func announces(_ words: String) -> some View {
        onChange(of: words, initial: true) {
            AccessibilityNotification.Announcement(words).post()
        }
    }
}

/// Thrown by a form's save to say what is wrong with one field.
struct FieldProblem: LocalizedError {
    let field: String
    let message: String

    init(_ field: String, _ message: String) {
        self.field = field
        self.message = message
    }

    var errorDescription: String? { message }
}

extension EnvironmentValues {
    @Entry var formState: FormState?
    /// The field a `FormRow` is about.
    @Entry var formField: FormFieldName?
}

struct FormFieldName: Hashable {
    let id: String
    let label: String
}

/// One field of a form: its label beside it, and what is wrong with it below.
struct FormRow<Content: View>: View {
    let label: String
    /// How the form's `save` and `field` name it.
    let field: String
    @ViewBuilder let content: Content
    @Environment(\.formState) private var state

    init(_ label: String, field: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.field = field
        self.content = content()
    }

    var body: some View {
        LabeledContent {
            VStack(alignment: .leading, spacing: 3) {
                content.environment(\.formField, FormFieldName(id: field, label: label))
                    .textFieldStyle(FieldAlone())
                if let problem = state?.problem(in: field) { ProblemText(problem) }
            }
        } label: {
            // The sheet makes room for it, rather than cutting it short.
            Text(label).fixedSize()
        }
    }
}

/// A row says what its field is. A label of the field's own is for VoiceOver, and in the form's
/// columns it would take the row's place.
private struct FieldAlone: TextFieldStyle {
    func _body(configuration: TextField<_Label>) -> some View { configuration.labelsHidden() }
}

/// The number in the field beside it, as it was read, while it is typed. `1.875` for `1,875` in Germany
/// is a thousand and more, which only the person can tell from a slip.
struct ReadingText: View {
    private let number: String?

    init(_ number: String?) { self.number = number }

    var body: some View {
        if let number {
            Text("= \(number)")
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .fixedSize()
                .accessibilityLabel("Read as \(number)")
        }
    }
}

/// A sentence about what is wrong.
struct ProblemText: View {
    private let sentence: String

    init(_ sentence: String) { self.sentence = sentence }

    @Environment(\.redWords) private var red

    var body: some View {
        Label(sentence, systemImage: "exclamationmark.circle.fill")
            .font(.subheadline)
            .foregroundStyle(red)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 320, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(sentence)
    }
}
