import AppKit
import PurserKit

/// A line at the foot of a window that asked for a sync: that it runs, then what it brought. It
/// takes no room while there is nothing to say.
final class SyncLine: NSView {
    private let label = NSTextField(labelWithString: "")
    private let link = NSButton(title: "Connections…", target: nil, action: nil)
    private let close = NSButton(title: "", target: nil, action: nil)
    private let edge = NSBox()
    private lazy var height = heightAnchor.constraint(equalToConstant: 0)
    private var dismiss: () -> Void = {}

    init() {
        super.init(frame: .zero)
        edge.boxType = .separator
        label.font = .monospacedDigitSystemFont(
            ofSize: NSFont.smallSystemFontSize, weight: .regular)
        label.lineBreakMode = .byTruncatingTail
        label.allowsExpansionToolTips = true
        label.isSelectable = true
        label.setAccessibilityIdentifier("sync.line")
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        link.isBordered = false
        link.controlSize = .small
        link.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        link.contentTintColor = .linkColor
        link.target = self
        link.action = #selector(openConnections)
        link.setAccessibilityLabel("Open Connections in Settings")
        close.isBordered = false
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")
        close.symbolConfiguration = .init(pointSize: 9, weight: .medium)
        close.contentTintColor = .secondaryLabelColor
        close.toolTip = "Close"
        close.target = self
        close.action = #selector(pressedClose)
        let row = NSStackView(views: [label, link, close])
        row.spacing = 8
        for part in [edge, row] as [NSView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            addSubview(part)
        }
        NSLayoutConstraint.activate([
            height,
            edge.topAnchor.constraint(equalTo: topAnchor),
            edge.leadingAnchor.constraint(equalTo: leadingAnchor),
            edge.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.centerXAnchor.constraint(equalTo: centerXAnchor),
            row.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    var text: String { isHidden ? "" : label.stringValue }
    var showsLink: Bool { !isHidden && !link.isHidden }

    func show(_ commands: AccountCommands) {
        dismiss = commands.leavePage
        guard let line = commands.line else {
            isHidden = true
            height.constant = 0
            return
        }
        isHidden = false
        height.constant = 24
        link.isHidden = !line.showsLink
        close.isHidden = line.isRunning
        if label.stringValue == line.words { return }
        label.stringValue = line.words
        guard let window else { return }
        NSAccessibility.post(
            element: window, notification: .announcementRequested,
            userInfo: [
                .announcement: line.words,
                .priority: NSAccessibilityPriorityLevel.medium.rawValue,
            ])
    }

    @objc private func openConnections() {
        (NSApp.delegate as? AppDelegate)?.showSettings(pane: "connections")
    }
    @objc private func pressedClose() { dismiss() }
}
