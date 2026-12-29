import AppKit
import PurserKit
import SwiftUI

/// What a pane does, apart from how it looks: its commands, and when it reads.
@MainActor protocol PaneHandling: CommandHandling {
    var work: PaneWork { get }
    func resume()
    func pause()
    /// Goes to a row, now or once it is read.
    func land(on row: String)
}

extension PaneHandling {
    func land(on row: String) {}
}

/// Makes a pane when it is first shown, so one that nobody opens reads nothing, and passes it the
/// window's commands.
@MainActor @Observable
final class PaneKeeper<Pane: PaneHandling>: CommandHandling,
    RowLanding
{
    private(set) var pane: Pane?
    @ObservationIgnored private let place: PanePlace
    @ObservationIgnored private let make: () -> Pane?
    /// Where to go once the pane is made.
    @ObservationIgnored private var landing: String?

    init(place: PanePlace, make: @escaping () -> Pane?) {
        self.place = place
        self.make = make
    }

    func follow(_ shows: Bool) {
        if shows, pane == nil {
            pane = make()
            pane?.work.place = place
        }
        shows ? pane?.resume() : pane?.pause()
        if shows, let pane, let landing {
            self.landing = nil
            pane.land(on: landing)
        }
    }

    func land(on row: String) {
        if let pane { pane.land(on: row) } else { landing = row }
    }

    func canPerform(_ command: CommandID) -> Bool { pane?.canPerform(command) ?? false }
    func commandTitle(_ command: CommandID) -> String? { pane?.commandTitle(command) }
    func commandStatus(_ command: CommandID) -> CommandStatus? { pane?.commandStatus(command) }
    func perform(_ command: CommandID) { pane?.perform(command) }
}

extension SettingsPaneController {
    /// A pane of one size.
    convenience init<Pane: PaneHandling, Content: View>(
        _ session: AppSession, width: CGFloat = 720, height: CGFloat,
        make: @escaping () -> Pane?, @ViewBuilder content: @escaping (Pane) -> Content
    ) {
        let place = PanePlace()
        let keeper = PaneKeeper(place: place, make: make)
        self.init(
            place: place, commands: keeper, follow: keeper.follow,
            content: KeptPane(session: session, keeper: keeper, content: content)
                .frame(width: width, height: height)
                .environment(\.settingHelpWidth, width - 40))
    }
}

/// Keeps the values' form that of the Mac's settings, also when those change.
private struct KeptPane<Pane: PaneHandling, Content: View>: View {
    let session: AppSession
    let keeper: PaneKeeper<Pane>
    @ViewBuilder let content: (Pane) -> Content

    var body: some View {
        if let pane = keeper.pane { content(pane).environment(\.values, session.values) }
    }
}

/// The changes a pane makes, and what they came to.
@MainActor @Observable final class PaneWork {
    private(set) var isBusy = false
    /// What the last action did.
    private(set) var note: String?
    @ObservationIgnored fileprivate(set) var place = PanePlace()
    @ObservationIgnored private var following: Task<Void, Never>?

    isolated deinit { following?.cancel() }

    /// Fills the pane's table now and after every change of what `read` touches. A view's
    /// `onChange` cannot do this: of two changes within one frame SwiftUI drops the second, and
    /// the table would stay without it.
    func follow(_ read: @escaping @MainActor @Sendable () -> Void, fill: @escaping () -> Void) {
        following?.cancel()
        following = Task {
            for await _ in Observations(read) { fill() }
        }
    }

    var window: NSWindow? { place.window }

    /// Does what a button asks. One at a time; its buttons are dimmed meanwhile.
    func run(_ failure: String, _ work: @escaping () async throws -> String?) {
        guard !isBusy else { return }
        isBusy = true
        note = nil
        Task {
            await attempt(failure, work)
            isBusy = false
        }
    }

    /// Saves a setting, which applies at once. Several can follow each other.
    func apply(_ failure: String, _ work: @escaping () async throws -> Void) {
        Task {
            await attempt(failure) {
                try await work()
                return nil
            }
        }
    }

    private func attempt(_ failure: String, _ work: @escaping () async throws -> String?) async {
        do {
            var said: String?
            try await commit { said = try await work() }
            say(said)
        } catch is CancellationError {
        } catch {
            if let window { Alerts.show(error, title: failure, in: window) }
        }
    }

    /// Makes a change no one call reverses, for a sheet that shows its own failure.
    func commit(_ work: @escaping () async throws -> Void) async throws {
        guard let window else { return try await work() }
        try await UndoableWrite.irreversibly(in: window, work)
    }

    func say(_ words: String?) {
        note = words
        if let words { AccessibilityNotification.Announcement(words).post() }
    }

    /// Asks before something that cannot be taken back.
    func ask(
        _ question: String, detail: String?, action: String, then work: @escaping () -> Void
    ) {
        guard let window else { return }
        Task {
            if await Alerts.confirm(
                question, detail: detail, action: action, undoable: false, in: window)
            {
                work()
            }
        }
    }
}

// MARK: Parts

/// + and − under a list.
struct ListButtons: View {
    let add: (label: String, isOn: Bool, act: () -> Void)
    let remove: (label: String, isOn: Bool, act: () -> Void)

    var body: some View {
        ControlGroup {
            Button(action: add.act) { Image(systemName: "plus") }
                .disabled(!add.isOn)
                .help(add.label)
                .accessibilityLabel(add.label)
            Button(action: remove.act) { Image(systemName: "minus") }
                .disabled(!remove.isOn)
                .help(remove.label)
                .accessibilityLabel(remove.label)
        }
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Add or Remove")
    }
}

/// How something stands, with a sign as well as a colour.
struct StateLabel: View {
    let state: FeedState

    var body: some View {
        if !state.words.isEmpty {
            Label {
                Text(state.words)
            } icon: {
                Image(systemName: state.symbol).foregroundStyle(Color(nsColor: state.color))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(state.words)
            .accessibilityAddTraits(.isStaticText)
        }
    }
}

extension FeedState {
    var symbol: String {
        switch tone {
        case .good: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .bad: "exclamationmark.octagon.fill"
        case .quiet: "circle.dashed"
        }
    }

    var color: NSColor {
        switch tone {
        case .good: .readableGreen
        case .warning: .readableOrange
        case .bad: .readableRed
        case .quiet: .secondaryLabelColor
        }
    }
}

/// A text setting. It applies on Return and when the field is left; a value that cannot be saved
/// stays, with the reason under it.
struct AppliedField: View {
    let label: String
    /// What is saved now.
    let value: String
    var width: CGFloat = 60
    var unit = ""
    var prompt = ""
    /// Returns what is wrong with the text. Nil when it was saved.
    let save: (String) async throws -> String?

    @State private var text = ""
    @State private var problem: String?
    @State private var isSaving = false
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                field
                    .frame(width: width)
                    .focused($isFocused)
                    .onSubmit(commit)
                if !unit.isEmpty { Text(unit).accessibilityHidden(true) }
            }
            if let problem { ProblemText(problem) }
        }
        .onChange(of: value, initial: true) {
            // Something typed is not lost to a change made elsewhere.
            if !isFocused || isSaving { text = value }
        }
        .onChange(of: isFocused) { if !isFocused { commit() } }
    }

    private var field: some View {
        // A title would be said beside the name, in a form.
        TextField("", text: $text, prompt: Text(prompt))
            .labelsHidden()
            .accessibilityLabel(unit.isEmpty ? label : "\(label), \(unit)")
    }

    private func commit() {
        guard !isSaving else { return }
        guard text != value else {
            problem = nil
            return
        }
        isSaving = true
        Task {
            do { problem = try await save(text) } catch { problem = ErrorWords(error).sentence }
            if let problem { AccessibilityNotification.Announcement(problem).post() }
            isSaving = false
        }
    }
}

/// What a test of a provider said.
struct TestWords: View {
    let result: TestResult

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if result.isGood {
                Label(result.words, systemImage: "checkmark.circle.fill")
                    .font(.subheadline)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(result.words)
            } else {
                ProblemText(result.words)
            }
            if let warning = result.warning { SettingHelp(warning) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
