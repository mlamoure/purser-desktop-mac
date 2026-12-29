import AppKit

/// A line at the foot of a window while its report is read: how far it is, and Cancel. It comes
/// after a moment, because most reports are read before anybody has to be told to wait.
final class ReportProgressLine: NSView {
    var onCancel: () -> Void = {}

    private let label = NSTextField(labelWithString: "")
    private let bar = NSProgressIndicator()
    private let cancel = NSButton(title: "Cancel", target: nil, action: nil)
    private let edge = NSBox()
    private lazy var height = heightAnchor.constraint(equalToConstant: 0)
    private var coming: Task<Void, Never>?

    init() {
        super.init(frame: .zero)
        edge.boxType = .separator
        label.font = .monospacedDigitSystemFont(
            ofSize: NSFont.smallSystemFontSize, weight: .regular)
        label.lineBreakMode = .byTruncatingTail
        label.setAccessibilityIdentifier("report.progress")
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        bar.style = .bar
        bar.controlSize = .small
        bar.minValue = 0
        bar.maxValue = 1
        bar.setAccessibilityLabel("Progress")
        cancel.controlSize = .small
        cancel.bezelStyle = .push
        cancel.target = self
        cancel.action = #selector(pressedCancel)
        cancel.setAccessibilityIdentifier("report.cancel")
        let row = NSStackView(views: [label, bar, cancel])
        row.spacing = 10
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
            bar.widthAnchor.constraint(equalToConstant: 140),
        ])
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    var text: String { label.stringValue }

    /// Something began whose end is not known yet.
    func begin(_ words: String) {
        label.stringValue = words
        bar.isIndeterminate = true
        guard coming == nil else { return }
        coming = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            isHidden = false
            height.constant = 30
            bar.startAnimation(nil)
            guard let window else { return }
            NSAccessibility.post(
                element: window, notification: .announcementRequested,
                userInfo: [
                    .announcement: label.stringValue,
                    .priority: NSAccessibilityPriorityLevel.medium.rawValue,
                ])
        }
    }

    func show(_ words: String, part: Float) {
        label.stringValue = words
        bar.isIndeterminate = false
        bar.doubleValue = .init(part)
    }

    func end() {
        coming?.cancel()
        coming = nil
        bar.stopAnimation(nil)
        isHidden = true
        height.constant = 0
    }

    @objc private func pressedCancel() { onCancel() }
}
