import PurserKit
import SwiftUI

/// A form in a sheet on its window, with Cancel and a button that names what it does.
///
/// It stays open until the save succeeds. What the server refuses shows by its field: the save
/// throws a `FieldProblem`, or `field` says which field an error is about.
///
///     FormSheet(title: "New Schedule", action: "Create Schedule", save: create) {
///         FormRow("Amount", field: "amount") { AmountFieldView(value: $amount, currency: "USD") }
///     }
///     .present(in: window)
struct FormSheet<Content: View>: View {
    let title: String
    let action: String
    var field: (any Error) -> String? = { _ in nil }
    /// The action is dimmed until this is so: for a form that starts without what it needs.
    var isReady: (FormState) -> Bool = { _ in true }
    /// What Return does, for a sheet that Return may have opened.
    var returnKey = SheetReturn.saves
    /// `.destructive` for what cannot be taken back.
    var role: ButtonRole?
    /// The fields scroll where they are taller than this. The title and the buttons stay.
    var mostHeight: CGFloat?
    let save: () async throws -> Void
    @ViewBuilder let content: Content

    @State private var state = FormState()
    @State private var place = WindowPlace()
    @State private var fieldsHeight: CGFloat = 0
    /// Since when what the sheet says has been there to read.
    @State private var shown: TimeInterval?
    @Environment(\.sheet) private var sheet
    @Environment(\.dismiss) private var dismiss
    @Environment(\.helpTopic) private var helpTopic

    var body: some View {
        SheetLayout {
            VStack(alignment: .leading, spacing: 16) {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                fields.disabled(state.isSaving)
                if let failure = state.failure { FailureView(words: failure) }
                HStack {
                    if let helpTopic { HelpButton(topic: helpTopic) }
                    if state.isSaving {
                        ProgressView().controlSize(.small).accessibilityLabel("Saving")
                    }
                    Spacer()
                    Button("Cancel", role: .cancel, action: close)
                        .keyboardShortcut(.cancelAction)
                    Button(action, role: role) {
                        if !returnKey.ignoresPress(sinceShown: shown) { submit(save) }
                    }
                    .keyboardShortcut(returnKey == .none ? nil : .defaultAction)
                    .disabled(!isReady(state))
                }
                // A save that is on its way cannot be called back.
                .disabled(state.isSaving)
            }
            .padding(20)
        }
        .background(WindowFinder(place: place))
        .sheetName(title)
        .environment(\.formState, state)
        .environment(\.formSubmit, FormSubmit(run: submit))
        .onAppear { if shown == nil { startReading() } }
        // The button comes on again with a new preview.
        .onChange(of: isReady(state)) { startReading() }
    }

    @ViewBuilder private var fields: some View {
        let form = Form { content }.formStyle(.columns)
        if let mostHeight {
            // As wide as the sheet, for the scroll bar to be at its edge.
            ScrollView {
                form.padding(.horizontal, 20).padding(.vertical, 4)
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { fieldsHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            // Scroll bars that always show would be there with nothing to scroll.
            .scrollIndicators(fieldsHeight > mostHeight ? .automatic : .never)
            .frame(maxHeight: mostHeight)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, -20)
            .padding(.vertical, -4)
        } else {
            form
        }
    }

    private func startReading() { shown = ProcessInfo.processInfo.systemUptime }

    private func close() {
        if let sheet { sheet.close() } else { dismiss() }
    }

    private func submit(_ save: @escaping () async throws -> Void, closes: Bool = true) {
        // Return leaves the field being typed in as it is; its last characters count too.
        place.endEditing()
        guard state.begin() else {
            startReading()
            return place.resumeEditing()
        }
        Task {
            do {
                try await save()
                state.finish()
                if closes { close() }
            } catch is CancellationError {
                // Nothing was sent: what is to be sent has changed, and is read first.
                startReading()
                state.finish()
                place.resumeEditing()
            } catch {
                startReading()
                let said = state.fail(error, field: field(error))
                AccessibilityNotification.Announcement(said).post()
                place.resumeEditing()
            }
        }
    }
}

/// Runs another action of a form as its save runs: nothing in the sheet changes and it does not
/// close while that is on its way, and a refusal shows in the form.
struct FormSubmit {
    fileprivate let run: @MainActor (@escaping () async throws -> Void, Bool) -> Void

    @MainActor func callAsFunction(
        closes: Bool, _ action: @escaping () async throws -> Void
    ) {
        run(action, closes)
    }
}

extension EnvironmentValues {
    /// Nil outside a `FormSheet`.
    @Entry var formSubmit: FormSubmit?
}

/// What Return does in a sheet.
enum SheetReturn {
    case saves
    /// Saves, but for the second press of a double Return: the first opened the sheet or changed what
    /// it says, so the second would approve what nobody has read.
    case savesOnceRead
    /// Nothing: the button is clicked.
    case none

    @MainActor func ignoresPress(sinceShown shown: TimeInterval?) -> Bool {
        guard self == .savesOnceRead else { return false }
        let event = NSApp.currentEvent
        if event?.type == .leftMouseUp || event?.type == .leftMouseDown { return false }
        // Return held down is still the first press.
        if event?.type == .keyDown, event?.isARepeat == true { return true }
        guard let shown else { return true }
        return ProcessInfo.processInfo.systemUptime - shown < NSEvent.doubleClickInterval
    }
}

/// Never narrower than a sheet looks right, nor than what is in it needs. A frame with a minimum
/// width says only the first, and the sheet would cut the rest.
private struct SheetLayout: Layout {
    private static let least: CGFloat = 380

    func sizeThatFits(
        proposal: ProposedViewSize, subviews: Subviews, cache: inout Void
    ) -> CGSize {
        let width = proposal.width.map { max($0, Self.least) }
        let sizes = subviews.map { $0.sizeThatFits(.init(width: width, height: proposal.height)) }
        return CGSize(
            width: max(Self.least, sizes.map(\.width).max() ?? 0),
            height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void
    ) {
        for view in subviews { view.place(at: bounds.origin, proposal: .init(bounds.size)) }
    }
}

/// What went wrong, with the server's own text behind Show Details.
struct FailureView: View {
    let words: ErrorWords
    @State private var showsDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ProblemText(words.sentence)
            if let details = words.details {
                Button(showsDetails ? "Hide Details" : "Show Details") { showsDetails.toggle() }
                    .buttonStyle(.link)
                    .font(.subheadline)
                if showsDetails {
                    Text(details)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 340, alignment: .leading)
                }
            }
        }
    }
}

extension EnvironmentValues {
    /// The AppKit sheet the view is in, when `present` put it there.
    @Entry var sheet: PresentedSheet?
}

extension View {
    /// Shows the view as a sheet on an AppKit window, and gives the sheet's own window. `ended`
    /// runs once the sheet has gone.
    @discardableResult
    func present(in window: NSWindow, ended: (() -> Void)? = nil) -> NSWindow {
        let presented = PresentedSheet()
        let host = NSHostingController(rootView: environment(\.sheet, presented))
        let sheet = NSWindow(contentViewController: host)
        sheet.styleMask = [.titled]
        // A form left open must not hold up quitting or a restart.
        sheet.preventsApplicationTerminationWhenModal = false
        presented.window = sheet
        // The first field has the keyboard from the first key on, not once SwiftUI gives it one.
        host.view.layoutSubtreeIfNeeded()
        sheet.initialFirstResponder = host.view.firstTextField
        window.frontSheet.beginSheet(sheet) { _ in ended?() }
        return sheet
    }
}

extension NSView {
    /// The first text field in it that can be typed in.
    var firstTextField: NSTextField? {
        if let field = self as? NSTextField, field.isEditable, field.isEnabled { return field }
        for view in subviews {
            if let field = view.firstTextField { return field }
        }
        return nil
    }
}

@MainActor
final class PresentedSheet {
    weak var window: NSWindow?

    func close() {
        if let window { window.sheetParent?.endSheet(window) }
    }
}

extension NSWindow {
    /// The sheet a new one goes on: the last of those that are open, or the window itself.
    var frontSheet: NSWindow {
        var window = self
        while let sheet = window.attachedSheet { window = sheet }
        return window
    }

    /// Once no sheet is on it. What is put on a sheet that is closing goes with it.
    func withoutSheets() async {
        for _ in 0..<200 where attachedSheet != nil {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
}

/// The window a SwiftUI view is in, and the field that has its keyboard focus.
@MainActor
private final class WindowPlace {
    weak var view: NSView?
    private weak var editing: NSView?

    func endEditing() {
        guard let window = view?.window else { return }
        let editor = window.firstResponder as? NSText
        editing =
            editor?.isFieldEditor == true
            ? editor?.delegate as? NSView : window.firstResponder as? NSView
        window.makeFirstResponder(nil)
    }

    /// Gives the keyboard back to what had it, or to the first field when that is gone: a refusal can
    /// make a field again. The fields are dimmed until SwiftUI has drawn the answer, and one that is
    /// dimmed takes no keyboard.
    func resumeEditing() {
        guard let editing, let window = view?.window else { return }
        Task { [weak editing, weak window] in
            for _ in 0..<40 {
                // Somewhere else by now: the sheet put it there, or the person did.
                guard let window, window.firstResponder === window else { return }
                let isThere = editing?.window === window
                if let next = isThere ? editing : window.contentView?.firstTextField,
                    next.acceptsFirstResponder, window.makeFirstResponder(next)
                {
                    return
                }
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
    }
}

private struct WindowFinder: NSViewRepresentable {
    let place: WindowPlace

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        place.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
