import AppKit

/// The line at the foot of a table: the count, the selection and its total.
final class TableStatusLine: NSView {
    private let label = NSTextField(labelWithString: "")

    var text: String {
        get { label.stringValue }
        set { if label.stringValue != newValue { label.stringValue = newValue } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        let edge = NSBox()
        edge.boxType = .separator
        label.font = .monospacedDigitSystemFont(
            ofSize: NSFont.smallSystemFontSize, weight: .regular)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.setAccessibilityIdentifier("table.status")
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for part in [edge, label] as [NSView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            addSubview(part)
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 24),
            edge.topAnchor.constraint(equalTo: topAnchor),
            edge.leadingAnchor.constraint(equalTo: leadingAnchor),
            edge.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }
}

/// Why a table has no rows, with one thing to do about it.
final class TableEmptyView: NSStackView {
    private let label = NSTextField(wrappingLabelWithString: "")
    private let button = NSButton(title: "", target: nil, action: nil)
    private var act: (() -> Void)?
    private let link = NSButton(title: "", target: nil, action: nil)
    private var follow: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        orientation = .vertical
        spacing = 12
        label.alignment = .center
        label.textColor = .secondaryLabelColor
        label.isSelectable = false
        button.bezelStyle = .push
        button.target = self
        button.action = #selector(pressed)
        addArrangedSubview(label)
        addArrangedSubview(button)
        link.isBordered = false
        link.contentTintColor = .linkColor
        link.target = self
        link.action = #selector(followed)
        addArrangedSubview(link)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    func show(
        _ text: String, button action: (String, () -> Void)?, link other: (String, () -> Void)?
    ) {
        label.stringValue = text
        button.isHidden = action == nil
        button.title = action?.0 ?? ""
        act = action?.1
        link.isHidden = other == nil
        link.title = other?.0 ?? ""
        follow = other?.1
    }

    @objc private func followed() { follow?() }

    @objc private func pressed() { act?() }
}
