import AppKit
import PurserKit

/// Says that this server is an inert copy: a status under the toolbar that stays for as long as it
/// is true, so it has no way to be closed.
final class InertBanner: NSView {
    init() {
        super.init(frame: .zero)
        let symbol = NSImageView(
            image: NSImage(
                systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)
                ?? NSImage())
        symbol.contentTintColor = .readableOrange
        symbol.setAccessibilityElement(false)
        let words = WrappingLine(AppSession.inertWords)
        words.setAccessibilityIdentifier("inert.banner")
        for view in [symbol, words] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        symbol.setContentHuggingPriority(.required, for: .horizontal)
        words.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            symbol.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            symbol.firstBaselineAnchor.constraint(equalTo: words.firstBaselineAnchor),
            words.leadingAnchor.constraint(equalTo: symbol.trailingAnchor, constant: 6),
            words.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            words.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            words.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }
}

/// Words that take the width they are given, on as many lines as they need there. A label of the
/// system's keeps the first width it was measured at.
final class WrappingLine: NSTextField {
    /// As `SidebarLabel`.
    override var allowsVibrancy: Bool { false }

    convenience init(_ words: String) {
        self.init(wrappingLabelWithString: words)
        isSelectable = false
        // Without a width yet, it would ask for none and be all height.
        preferredMaxLayoutWidth = 320
    }

    override func layout() {
        super.layout()
        if bounds.width > 0, abs(preferredMaxLayoutWidth - bounds.width) > 0.5 {
            preferredMaxLayoutWidth = bounds.width
        }
    }
}

/// The banner over a main window's page.
final class InertBar: NSSplitViewItemAccessoryViewController {
    override func loadView() { view = InertBanner() }

    func show(_ isInert: Bool) {
        loadViewIfNeeded()
        if isHidden == isInert { isHidden = !isInert }
        // The room is gone, but VoiceOver would still find what is in it.
        view.isHidden = !isInert
    }
}

/// The banner over the panes of the Settings window and over the steps of an import.
final class InertTitlebarBar: NSTitlebarAccessoryViewController {
    override func loadView() {
        view = InertBanner()
        layoutAttribute = .bottom
    }

    func show(_ isInert: Bool) {
        loadViewIfNeeded()
        if isHidden == isInert { isHidden = !isInert }
        view.isHidden = !isInert
    }
}
