import AppKit
import PurserKit
import SwiftUI

/// Settings › Overview: every section with how it stands now, each opening its place, and a search
/// that finds them by the web's names.
@Observable final class SettingsOverviewPane: PaneHandling {
    static let width: CGFloat = 720
    static let height: CGFloat = 600

    let model: SettingsOverviewModel
    let work = PaneWork()
    var text = "" {
        didSet {
            if text != oldValue { announce() }
        }
    }
    @ObservationIgnored let search = NSSearchField()

    static func make(_ session: AppSession) -> NSViewController {
        SettingsPaneController(session, width: width, height: height) {
            SettingsOverviewModel(session: session).map(SettingsOverviewPane.init)
        } content: {
            SettingsOverviewView(pane: $0)
        }
    }

    init(_ model: SettingsOverviewModel) { self.model = model }

    func resume() { model.resume() }
    func pause() { model.pause() }

    var isSearching: Bool { !text.allSatisfy(\.isWhitespace) }
    var places: [SettingsSection] {
        SettingsSection.list(matching: text, forAdministrator: model.isAdministrator)
    }

    func open(_ place: SettingsSection) { SettingsRegistry.open(place.pane, place.row) }

    /// Return in the search field.
    func openBest() {
        if let best = SettingsSection.best(places, for: text) { open(best) }
    }

    /// VoiceOver stays in the field while the list under it changes.
    private func announce() {
        guard isSearching else { return }
        let count = places.count
        let words = count == 0 ? "No results" : count == 1 ? "1 result" : "\(count) results"
        AccessibilityNotification.Announcement(words).post()
    }

    func canPerform(_ command: CommandID) -> Bool { command == .find }
    func perform(_ command: CommandID) {
        if command == .find { search.window?.makeFirstResponder(search) }
    }
}

struct SettingsOverviewView: View {
    @Bindable var pane: SettingsOverviewPane

    var body: some View {
        let places = pane.places
        VStack(spacing: 0) {
            SearchField(field: pane.search, text: $pane.text, submit: pane.openBest)
                .frame(width: 260)
                .padding(.top, 16)
            // Ages go on by themselves.
            TimelineView(.periodic(from: .now, by: 60)) { time in
                Form {
                    ForEach(SettingsSection.Group.allCases) { group in
                        let found = places.filter { $0.group == group }
                        if !found.isEmpty {
                            Section {
                                ForEach(found) { row($0, time.date) }
                            } header: {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(group.rawValue)
                                    if let note = group.note {
                                        Text(note).font(.subheadline).fontWeight(.regular)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
                .formStyle(.grouped)
            }
            .overlay {
                if places.isEmpty { ContentUnavailableView.search(text: pane.text) }
            }
        }
    }

    private func row(_ place: SettingsSection, _ now: Date) -> some View {
        PlaceRow(
            place: place, detail: pane.model.detail(of: place.id, now: now) ?? place.about,
            state: pane.model.state(of: place.id, now: now)
        ) { pane.open(place) }
    }
}

/// A section: its name, what it is for or holds, how it stands, and the way there.
private struct PlaceRow: View {
    let place: SettingsSection
    let detail: String
    let state: FeedState?
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(place.name)
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                if let state {
                    if state.tone == .quiet {
                        Text(state.words).foregroundStyle(.secondary)
                    } else {
                        StateLabel(state: state)
                    }
                }
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // The button's own element: one made in its place never says that it has the keyboard.
        .accessibilityLabel(place.name)
        .accessibilityValue([state?.words, detail].compactMap(\.self).joined(separator: ", "))
        .accessibilityIdentifier("place.\(place.id.rawValue)")
    }

    private var symbol: String {
        SettingsRegistry.panes.first { $0.id == place.pane }?.symbol ?? "gearshape"
    }
}

/// The system's search field: Escape empties it, Return opens what fits best.
private struct SearchField: NSViewRepresentable {
    let field: NSSearchField
    @Binding var text: String
    let submit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSSearchField {
        field.placeholderString = "Search Settings"
        field.setAccessibilityLabel("Search Settings")
        field.setAccessibilityIdentifier("places.search")
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.change = { text = $0 }
        context.coordinator.submit = submit
        if field.stringValue != text { field.stringValue = text }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var change: (String) -> Void = { _ in }
        var submit: () -> Void = {}

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSSearchField { change(field.stringValue) }
        }

        func control(
            _ control: NSControl, textView: NSTextView, doCommandBy command: Selector
        ) -> Bool {
            guard command == #selector(NSResponder.insertNewline) else { return false }
            submit()
            return true
        }
    }
}
