import AppKit
import PurserKit

/// Stands in for a page that is not built yet.
final class PlaceholderPage: NSViewController, Page {
    private let route: Route
    private let context: PageContext

    init(route: Route, context: PageContext) {
        self.route = route
        self.context = context
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    var pageTitle: String { context.session.title(of: route) }
    var pageSubtitle: String? { nil }
    var views: [PageView] { [] }
    var currentView: String?
    var toolbarCommands: [CommandID] { [] }
    var agentAnchor: AgentAnchor? { nil }

    override func loadView() { view = MessageView("This page is not built yet.") }

    func saveState() -> Data? { nil }
    func restoreState(_ data: Data) {}
    func search(_ text: String) {}
    func canPerform(_ command: CommandID) -> Bool { false }
    func perform(_ command: CommandID) {}
}

/// Stands in for the agent's pane.
final class AgentPanePlaceholder: NSViewController {
    override func loadView() { view = MessageView("The agent is not built yet.") }
}

/// A sentence in the middle of an area with nothing else to show, with one button or none.
final class MessageView: NSView {
    private let button: NSButton?
    private let action: () -> Void

    init(_ sentence: String, button title: String? = nil, action: @escaping () -> Void = {}) {
        button = title.map { NSButton(title: $0, target: nil, action: nil) }
        self.action = action
        super.init(frame: .zero)
        let label = NSTextField(wrappingLabelWithString: sentence)
        label.alignment = .center
        label.textColor = .secondaryLabelColor
        label.preferredMaxLayoutWidth = 380
        button?.target = self
        button?.action = #selector(press)
        let stack = NSStackView(views: [label] + (button.map { [$0] } ?? []))
        stack.orientation = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: safeAreaLayoutGuide.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: safeAreaLayoutGuide.centerYAnchor),
            stack.widthAnchor.constraint(
                lessThanOrEqualTo: safeAreaLayoutGuide.widthAnchor, constant: -40),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    @objc private func press() { action() }
}
