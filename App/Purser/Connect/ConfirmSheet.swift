import AppKit
import PurserKit

/// Asks "Is this your Purser?" before anything is trusted.
///
/// Return does nothing until the person has moved to a button, so a key pressed out of habit
/// trusts no server. Escape cancels.
final class ConfirmSheet: NSViewController {
    /// The server the sheet shows, and the only one its button can trust.
    let link: ConnectLink
    private let version: String
    /// The server this one would take the place of.
    private let replaced: String?
    private let answer: (_ trusts: Bool) -> Void
    private let problem = ConfirmSheet.words("")
    private var hasAnswered = false

    private static let width: CGFloat = 440

    init(
        link: ConnectLink, version: String, replaced: String?,
        answer: @escaping (_ trusts: Bool) -> Void
    ) {
        self.link = link
        self.version = version
        self.replaced = replaced
        self.answer = answer
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    /// Another link was opened meanwhile, for example.
    func show(problem sentence: String?) {
        problem.stringValue = sentence ?? ""
        problem.isHidden = sentence == nil
        if let sentence, isViewLoaded {
            NSAccessibility.post(
                element: view.window ?? view, notification: .announcementRequested,
                userInfo: [.announcement: sentence])
        }
    }

    // MARK: The view

    let trust = SheetButton(title: "Trust This Server", target: nil, action: nil)
    let cancel = SheetButton(title: "Cancel", target: nil, action: nil)

    override func loadView() {
        let question = Self.words(ConnectWords.isThisYours(link.hostLine))
        question.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        // A long name is shown to its end: that is where an address says whose it is.
        question.lineBreakMode = .byCharWrapping
        question.setAccessibilityIdentifier("connect.question")

        let address = Self.value(link.hostLine)
        address.lineBreakMode = .byCharWrapping
        address.setAccessibilityIdentifier("connect.address")
        let release = Self.value("Purser \(version)")
        release.setAccessibilityIdentifier("connect.version")
        let authority: NSTextField
        if let groups = link.fingerprintGroups {
            authority = FingerprintField(groups)
        } else {
            authority = Self.value(ConnectWords.systemTrust)
        }
        let authorityName = link.fingerprintGroups == nil ? "Certificate:" : "Fingerprint:"
        let names = ["Address:", "Version:", authorityName].map(Self.label)
        let grid = NSGridView(
            views: Array(zip(names, [address, release, authority])).map { [$0, $1] })
        grid.column(at: 0).xPlacement = .trailing
        // Otherwise it takes the width that is left over, and only at the second layout.
        grid.column(at: 0).width = names.map(\.fittingSize.width).max() ?? 0
        grid.rowAlignment = .firstBaseline
        grid.rowSpacing = 6
        grid.columnSpacing = 8

        let help = Self.words(
            link.fingerprintGroups == nil ? ConnectWords.compareAddress : ConnectWords.compare)
        help.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        help.textColor = .secondaryLabelColor
        problem.textColor = .readableRed
        problem.setAccessibilityIdentifier("connect.problem")
        show(problem: nil)

        (trust.target, trust.action) = (self, #selector(trustServer))
        trust.setAccessibilityIdentifier("connect.trust")
        (cancel.target, cancel.action) = (self, #selector(cancelOperation))
        cancel.setAccessibilityIdentifier("connect.cancel")
        let buttons = NSStackView(views: [cancel, trust])
        let foot = NSView()
        foot.addSubview(buttons)
        buttons.translatesAutoresizingMaskIntoConstraints = false

        var parts = [question, grid, help]
        if let replaced { parts.append(Self.words(ConnectWords.replaces(replaced))) }
        parts += [problem, foot]
        let stack = NSStackView(views: parts)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false

        let root = SheetView()
        root.cancel = { [weak self] in self?.cancelOperation(nil) }
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -20),
            stack.widthAnchor.constraint(equalToConstant: Self.width),
            foot.widthAnchor.constraint(equalTo: stack.widthAnchor),
            buttons.topAnchor.constraint(equalTo: foot.topAnchor),
            buttons.bottomAnchor.constraint(equalTo: foot.bottomAnchor),
            buttons.trailingAnchor.constraint(equalTo: foot.trailingAnchor),
        ])
        view = root
    }

    /// The sheet's window. The keyboard starts on no button.
    func makeWindow() -> NSWindow {
        let window = NSWindow(contentViewController: self)
        window.styleMask = [.titled]
        window.title = ConnectWords.isThisYours(link.hostLine)
        // An open question must not hold up quitting or a restart.
        window.preventsApplicationTerminationWhenModal = false
        window.autorecalculatesKeyViewLoop = false
        window.initialFirstResponder = view
        view.nextKeyView = cancel
        cancel.nextKeyView = trust
        trust.nextKeyView = view
        return window
    }

    // MARK: Answering

    @objc private func trustServer() { finish(true) }

    override func cancelOperation(_ sender: Any?) { finish(false) }

    private func finish(_ trusts: Bool) {
        guard !hasAnswered else { return }
        hasAnswered = true
        answer(trusts)
    }

    // MARK: Parts

    private static func words(_ sentence: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: sentence)
        label.isSelectable = false
        label.preferredMaxLayoutWidth = width
        return label
    }

    private static func label(_ name: String) -> NSTextField {
        let label = NSTextField(labelWithString: name)
        label.alignment = .right
        return label
    }

    private static func value(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.isSelectable = true
        label.preferredMaxLayoutWidth = 330
        return label
    }
}

/// Has the keyboard when the sheet opens, and does nothing with Return.
private final class SheetView: NSView {
    var cancel: () -> Void = {}

    override var acceptsFirstResponder: Bool { true }

    /// Also while a value is selected, whose text view would keep Escape to itself.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.charactersIgnoringModifiers == "\u{1B}" {
            cancel()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// A button Tab always reaches, whatever the Mac's Keyboard Navigation setting, and Return presses
/// once it has the keyboard. It is never the window's default button.
final class SheetButton: NSButton {
    override var canBecomeKeyView: Bool { !isHiddenOrHasHiddenAncestor && isEnabled }
    override var acceptsFirstResponder: Bool { isEnabled }

    override func keyDown(with event: NSEvent) {
        if ["\r", "\u{3}"].contains(event.charactersIgnoringModifiers) {
            performClick(nil)
        } else {
            super.keyDown(with: event)
        }
    }
}
