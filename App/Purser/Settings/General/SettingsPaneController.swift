import AppKit
import PurserKit
import SwiftUI

/// Where a pane is: for the questions and sheets it opens.
@MainActor final class PanePlace {
    weak var controller: NSViewController?
    var window: NSWindow? { controller?.viewIfLoaded?.window }

    /// The window the pane has left, by its own closing or for another pane. Nil while it shows.
    fileprivate(set) weak var left: NSWindow?
    fileprivate(set) var hasLeft = false

    /// Where to ask about an edit that leaving the pane sends: the pane that took its place is in
    /// the same window. Nil when the window was closed.
    var questionWindow: NSWindow? {
        guard hasLeft else { return window }
        return window == nil && left?.isVisible == true ? left : nil
    }
}

/// A pane of SwiftUI in the Settings window. The window takes the size the pane asks for.
final class SettingsPaneController: NSHostingController<AnyView>, CommandHandling {
    /// Told when the pane comes on screen and when it leaves, so that it reads only while it shows.
    private let follow: (Bool) -> Void
    private let place: PanePlace
    /// What has the keyboard when the pane comes up. The window chooses when it is nil.
    private weak var keyboard: NSView?
    /// What does the pane's commands wherever the keyboard is in it, beside its tables' own.
    let commands: (any CommandHandling)?
    /// Goes to a place in the pane that a link or the Overview names.
    let landing: (any RowLanding)?

    init(
        place: PanePlace, keyboard: NSView? = nil, commands: (any CommandHandling)? = nil,
        landing: (any RowLanding)? = nil, follow: @escaping (Bool) -> Void, content: some View
    ) {
        self.follow = follow
        self.place = place
        self.keyboard = keyboard
        self.commands = commands
        self.landing = landing ?? commands as? any RowLanding
        super.init(rootView: AnyView(content))
        sizingOptions = [.preferredContentSize]
        place.controller = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override func viewWillAppear() {
        super.viewWillAppear()
        place.hasLeft = false
        follow(true)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.setAccessibilityLabel(title)
        if let keyboard { takeKeyboard(keyboard) }
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        place.left = view.window
        // Leaving a field sends what was typed in it, also when the window closes.
        if let window = view.window, let responder = window.firstResponder as? NSView,
            responder.isDescendant(of: view)
        {
            window.makeFirstResponder(nil)
        }
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        place.hasLeft = true
        follow(false)
    }

    func canPerform(_ command: CommandID) -> Bool { commands?.canPerform(command) ?? false }
    func commandTitle(_ command: CommandID) -> String? { commands?.commandTitle(command) }
    func commandStatus(_ command: CommandID) -> CommandStatus? { commands?.commandStatus(command) }
    func perform(_ command: CommandID) { commands?.perform(command) }
}

extension NSViewController {
    /// Gives a table the keyboard when it comes up. The Settings window's tabs choose a view of
    /// their own just after a pane has appeared, so this comes again after them.
    func takeKeyboard(_ table: NSView) {
        if table.window != nil { view.window?.makeFirstResponder(table) }
        Task { [weak table] in
            guard let table, let window = table.window, window.attachedSheet == nil else { return }
            window.makeFirstResponder(table)
        }
    }
}

/// The room of every pane here: as wide as its tables need, as high as its content up to a limit,
/// and scrolling beyond it.
struct PaneScroll<Content: View>: View {
    static var tallest: CGFloat { 600 }

    var width: CGFloat = 840
    /// It goes back to its top each time this changes.
    var landings = 0
    @ViewBuilder let content: Content
    @State private var height: CGFloat = 320
    @State private var position = ScrollPosition(edge: .top)

    var body: some View {
        ScrollView {
            content
                .padding(20)
                .frame(width: width, alignment: .topLeading)
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: {
                    height = $0
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollPosition($position)
        .onChange(of: landings) { position.scrollTo(edge: .top) }
        .frame(width: width, height: min(max(height, 120), Self.tallest))
    }
}
