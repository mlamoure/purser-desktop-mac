import PurserKit
import SwiftUI

/// Sends the changes of one control, one after the other, and keeps what went wrong with the last.
@MainActor @Observable final class SettingWrite {
    private(set) var problem: String?
    private(set) var isSending = false

    @ObservationIgnored private var last: Task<Void, Never>?
    @ObservationIgnored private var sends = 0

    func send(_ work: @escaping () async throws -> Void) {
        let before = last
        sends += 1
        let send = sends
        isSending = true
        last = Task {
            await before?.value
            var said: String?
            do { try await work() } catch is CancellationError {} catch {
                said = ErrorWords(error).sentence
            }
            guard send == sends else { return }
            isSending = false
            problem = said
            if let said { AccessibilityNotification.Announcement(said).post() }
        }
    }

    func clear() { problem = nil }
}

/// What a setting does, under its control.
struct SettingHelp: View {
    private let text: AttributedString
    @Environment(\.settingHelpWidth) private var width

    /// Shown as it is: nothing in it becomes a link.
    init(_ text: String) { self.text = AttributedString(text) }
    init(_ text: AttributedString) { self.text = text }

    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: width, alignment: .leading)
    }
}

extension EnvironmentValues {
    /// How wide an explanation runs: narrower in a sheet, where a column of labels is beside it.
    @Entry var settingHelpWidth: CGFloat = 500
}

/// A heading inside a pane.
struct PaneHeading: View {
    private let title: String

    init(_ title: String) { self.title = title }

    var body: some View { Text(title).font(.headline).accessibilityAddTraits(.isHeader) }
}

/// A line of a pane: the label beside the control, and under it what the control does.
struct SettingRow<Content: View>: View {
    let label: String
    var help: String?
    @ViewBuilder let content: Content

    var body: some View {
        LabeledContent {
            VStack(alignment: .leading, spacing: 4) {
                content
                if let help { SettingHelp(help) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Text(label)
        }
    }
}

/// A text field whose change applies when the person leaves it or presses Return. What cannot be
/// used stays in it with the reason, and is not sent; Escape brings back what applies.
struct SettingField: View {
    let label: String
    let id: String
    /// What applies now.
    let value: String
    var prompt = ""
    var width: CGFloat = 260
    /// Words after a short field: "days".
    var unit: String?
    /// Several values, one a line: the field grows, and ⌥Return starts a line. An edit is dropped
    /// when the list changes under it.
    var isList = false
    let apply: (String) async throws -> Void

    @State private var draft = SettingDraft()
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                TextField(
                    // A title would be said beside the name below, in a form.
                    "", text: $draft.text, prompt: Text(prompt),
                    axis: isList ? .vertical : .horizontal
                )
                .lineLimit(isList ? 2...8 : 1...1)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(unit == nil ? .leading : .trailing)
                .frame(width: width)
                .focused($isFocused)
                .onSubmit { draft.commit(again: true, apply) }
                .onKeyPress(.escape) { draft.revert() ? .handled : .ignored }
                .accessibilityLabel(label)
                .accessibilityIdentifier(id)
                if let unit { Text(unit) }
            }
            if let problem = draft.problem {
                ProblemText(problem).accessibilityIdentifier("\(id).problem")
            }
        }
        .onAppear { draft.start(value, isList: isList) }
        .onChange(of: value) { draft.applies(value, isFocused: isFocused) }
        .onChange(of: isFocused) { if !isFocused { draft.commit(again: false, apply) } }
        // Another segment was chosen with the pointer, which does not take the keyboard first.
        .onDisappear { draft.commit(again: false, apply) }
    }
}

/// A pop-up menu whose choice applies at once.
struct SettingPicker<Choice: Hashable & Sendable>: View {
    let label: String
    let id: String
    let value: Choice
    let choices: [(value: Choice, words: String)]
    let apply: (Choice) async throws -> Void

    @State private var chosen: Choice?
    @State private var write = SettingWrite()

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Picker(label, selection: selection) {
                ForEach(choices, id: \.value) { Text(verbatim: $0.words).tag($0.value) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            .accessibilityIdentifier(id)
            if let problem = write.problem { ProblemText(problem) }
        }
    }

    private var selection: Binding<Choice> {
        Binding {
            chosen ?? value
        } set: { new in
            guard new != (chosen ?? value) else { return }
            chosen = new
            write.send {
                // Afterwards the server says what applies, also when it refused.
                defer { if chosen == new { chosen = nil } }
                try await apply(new)
            }
        }
    }
}

/// Copies its text, and says that it did.
struct CopyButton: View {
    let title: String
    let id: String
    /// Asked when it is pressed: nothing else may keep a secret.
    let text: () -> String?
    /// Tells clipboard managers to leave it alone.
    var isSecret = false
    var onCopy: () -> Void = {}
    @State private var copies = 0
    @State private var hasCopied = false

    /// The mark by which clipboard managers know what not to keep.
    static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    var body: some View {
        Button(hasCopied ? "Copied" : title) {
            guard let text = text() else { return }
            Self.copy(text, isSecret: isSecret)
            copies += 1
            hasCopied = true
            onCopy()
            AccessibilityNotification.Announcement("Copied").post()
        }
        .accessibilityIdentifier(id)
        .task(id: copies) {
            guard copies > 0, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            hasCopied = false
        }
    }

    static func copy(_ text: String, isSecret: Bool, to pasteboard: NSPasteboard = .general) {
        if isSecret {
            // Not for the person's other devices.
            pasteboard.prepareForNewContents(with: .currentHostOnly)
        } else {
            pasteboard.clearContents()
        }
        pasteboard.setString(text, forType: .string)
        if isSecret { pasteboard.setString("", forType: concealed) }
    }
}
