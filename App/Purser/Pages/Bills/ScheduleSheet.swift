import PurserAPI
import PurserKit
import SwiftUI

/// The form of a scheduled transaction, in a sheet: what it is, when it happens, and how Purser
/// matches it. Another page may present it too; `save` gets the form when it is complete.
///
/// It is not a `FormSheet`, because it is long: its groups scroll while the buttons, and what is
/// still missing, stay in view.
struct ScheduleSheet: View {
    typealias Account = Components.Schemas.AccountOut

    @State var form: ScheduleForm
    /// What an existing one is called.
    let name: String?
    let categories: [Account]
    let today: LedgerDay
    let client: PurserClient?
    let save: (ScheduleForm) async throws -> Void
    var close: () -> Void = {}
    /// Ends the typing in a field, so that its last characters count.
    var endEditing: () -> Void = {}

    @State private var state = FormState()
    @Environment(\.values) private var values

    private var isNew: Bool { form.existing == nil }

    var body: some View {
        VStack(spacing: 0) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .sheetName(title)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(EdgeInsets(top: 16, leading: 20, bottom: 0, trailing: 20))
            Form {
                Section {
                    ScheduleWhat(form: $form, categories: categories, client: client)
                    if !form.isTransfer {
                        ScheduleSplitRows(form: $form, categories: categories, client: client)
                    }
                } header: {
                    header(
                        "What it is",
                        form.card == nil
                            ? "The account, what it is called and how much."
                            : "A payment from one of your accounts to a credit card.")
                }
                Section {
                    ScheduleWhen(form: $form, today: today)
                } header: {
                    header("When it happens", values.summary(form))
                }
                Section {
                    ScheduleMatch(form: $form, client: client)
                } header: {
                    header(
                        "How Purser matches it to a transaction",
                        "A bank transaction is matched to this on its own only when all three "
                            + "agree.")
                }
            }
            .formStyle(.grouped)
            .textFieldStyle(.roundedBorder)
            .disabled(state.isSaving)
            .environment(\.formState, state)
            Divider()
            foot.padding(16)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private var title: String {
        isNew ? "New Scheduled Transaction" : "Edit \(name ?? "scheduled transaction")"
    }

    private func header(_ title: String, _ about: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            Text(about).font(.subheadline).foregroundStyle(.secondary)
        }
        .textCase(nil)
    }

    private var foot: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let failure = state.failure { FailureView(words: failure) }
            HStack {
                HelpButton(topic: .bills)
                if state.isSaving {
                    ProgressView().controlSize(.small).accessibilityLabel("Saving")
                } else if let missing = form.missing {
                    Text(missing)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("schedule.missing")
                }
                Spacer()
                Button("Cancel", role: .cancel, action: close)
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "Create" : "Save", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(form.missing != nil)
            }
            .disabled(state.isSaving)
        }
    }

    private func submit() {
        endEditing()
        Task {
            // The field that was being typed in has given its value by now.
            guard form.missing == nil, state.begin() else { return }
            do {
                try await save(form)
                state.finish()
                close()
            } catch is CancellationError {
                state.finish()
            } catch {
                let said = state.fail(error, field: nil)
                AccessibilityNotification.Announcement(said).post()
            }
        }
    }

    /// Shows it on a window, as tall as the window allows.
    func present(in window: NSWindow, values: Values) {
        let sheet = NSWindow(
            contentRect: .zero, styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        sheet.isReleasedWhenClosed = false
        // A form left open must not hold up quitting or a restart.
        sheet.preventsApplicationTerminationWhenModal = false
        var content = self
        content.close = { [weak sheet] in
            guard let sheet else { return }
            sheet.sheetParent?.endSheet(sheet)
        }
        content.endEditing = { [weak sheet] in _ = sheet?.makeFirstResponder(nil) }
        let host = NSHostingController(rootView: content.environment(\.values, values))
        host.sizingOptions = []
        sheet.contentViewController = host
        sheet.title = title
        sheet.contentMinSize = NSSize(width: 620, height: 400)
        let room = window.contentLayoutRect.height - 24
        sheet.setContentSize(NSSize(width: 680, height: min(760, max(440, room))))
        // The first field has the keyboard from the first key on, not once SwiftUI gives it one.
        host.view.layoutSubtreeIfNeeded()
        sheet.initialFirstResponder = host.view.firstTextField
        window.frontSheet.beginSheet(sheet)
    }
}

extension View {
    /// A text field of a form's row, whose words start at its leading edge as a category's do. The
    /// form would set them at the other one.
    func formText(width: CGFloat) -> some View {
        labelsHidden().multilineTextAlignment(.leading).frame(width: width)
    }
}

/// Why something is as it is, under a field.
struct FormHelp: View {
    private let words: String

    init(_ words: String) { self.words = words }

    var body: some View {
        Text(words)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A control with why it is as it is under it, both at the form's trailing edge.
struct Explained<Content: View>: View {
    let help: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            content
            if let help {
                FormHelp(help).multilineTextAlignment(.trailing).frame(
                    maxWidth: 360, alignment: .trailing)
            }
        }
    }
}

/// A small whole number, typed or stepped.
struct NumberField: View {
    let label: String
    @Binding var value: Int
    let range: ClosedRange<Int>

    var body: some View {
        HStack(spacing: 4) {
            TextField(
                label,
                value: Binding {
                    value
                } set: {
                    value = min(max($0, range.lowerBound), range.upperBound)
                }, format: .number
            )
            .labelsHidden()
            .multilineTextAlignment(.trailing)
            .frame(width: 44)
            Stepper(label, value: $value, in: range).labelsHidden()
        }
    }
}
