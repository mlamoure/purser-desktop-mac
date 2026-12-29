import AppKit
import PurserKit
import SwiftUI

/// A time zone by its name: typing completes it, and ↓ opens them all. What is chosen from the
/// list applies at once, and what is typed when the person leaves the field or presses Return.
final class TimeZoneField: NSComboBox {
    /// What the person settled on.
    var onCommit: ((String) -> Void)?
    /// Escape: back to what applies.
    var onRevert: (() -> Void)?

    private var shown = ""
    private var watching: [any NSObjectProtocol] = []
    private var isOpen = false

    init(zone: String) {
        super.init(frame: .zero)
        completes = true
        numberOfVisibleItems = 16
        usesSingleLineMode = true
        cell?.isScrollable = true
        show(zone)
        watch(NSComboBox.willPopUpNotification) { $0.isOpen = true }
        watch(NSComboBox.willDismissNotification) {
            $0.isOpen = false
            $0.commitSoon()
        }
        watch(NSComboBox.selectionDidChangeNotification) {
            // While the list is open the arrow keys only move through it.
            if !$0.isOpen { $0.commitSoon() }
        }
    }

    private func watch(
        _ name: Notification.Name, _ act: @escaping @MainActor (TimeZoneField) -> Void
    ) {
        watching.append(
            NotificationCenter.default.addObserver(forName: name, object: self, queue: .main) {
                [weak self] _ in
                MainActor.assumeIsolated { if let self { act(self) } }
            })
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    isolated deinit { watching.forEach(NotificationCenter.default.removeObserver) }

    /// Shows the zone that applies. A text that was refused stays until the person changes it.
    func show(_ zone: String) {
        guard zone != shown else { return }
        shown = zone
        removeAllItems()
        addItems(withObjectValues: TimeZoneChoices.list(current: zone))
        stringValue = zone
    }

    func revert() { stringValue = shown }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        commit()
    }

    override func cancelOperation(_ sender: Any?) {
        revert()
        currentEditor()?.selectAll(nil)
        onRevert?()
    }

    /// The combo box writes the chosen text into the field after it says that it was chosen.
    private func commitSoon() { Task { [weak self] in self?.commit() } }

    private func commit() {
        let meant = TimeZoneChoices.meant(stringValue, current: shown)
        if meant.isEmpty { return revert() }
        if meant != stringValue { stringValue = meant }
        onCommit?(meant)
    }
}

/// The household's time zone, applied like any other setting.
struct TimeZoneSetting: View {
    static let label = "Household time zone"

    let zone: String
    let apply: (String) async throws -> Void
    @State private var write = SettingWrite()
    @State private var sent: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                TimeZoneFieldView(zone: zone, commit: commit) { write.clear() }
                    .frame(width: 240)
                    // A combo box reports a baseline above its text's.
                    .alignmentGuide(.firstTextBaseline) { field in
                        (field.height
                            + NSFont.systemFont(ofSize: NSFont.systemFontSize).capHeight) / 2
                    }
                let here = TimeZoneChoices.ofThisMac
                if here != zone {
                    Button("Use \(here)") { commit(here) }
                        .accessibilityIdentifier("general.time-zone.here")
                }
            }
            if let problem = write.problem {
                ProblemText(problem).accessibilityIdentifier("general.time-zone.problem")
            }
        }
    }

    private func commit(_ new: String) {
        guard new != zone else { return write.clear() }
        // Choosing from the list and then leaving the field is one change.
        if new == sent, write.isSending { return }
        sent = new
        write.send { try await apply(new) }
    }
}

private struct TimeZoneFieldView: NSViewRepresentable {
    let zone: String
    let commit: (String) -> Void
    let revert: () -> Void

    func makeNSView(context: Context) -> TimeZoneField {
        let field = TimeZoneField(zone: zone)
        field.setAccessibilityLabel(TimeZoneSetting.label)
        field.setAccessibilityIdentifier("general.time-zone")
        return field
    }

    func updateNSView(_ field: TimeZoneField, context: Context) {
        field.show(zone)
        field.onCommit = commit
        field.onRevert = revert
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: TimeZoneField, context: Context)
        -> CGSize?
    {
        CGSize(width: proposal.width ?? 240, height: nsView.intrinsicContentSize.height)
    }
}
