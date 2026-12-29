import AppKit

/// The sidebar, the page and the agent's pane. `PaneFit` decides which of them there is room for.
final class MainSplitController: NSSplitViewController {
    private(set) var fit: PaneFit
    /// A pane was shown, hidden or resized.
    var onChange: () -> Void = {}

    private let sidebarItem: NSSplitViewItem
    private let agentItem: NSSplitViewItem
    private var isApplying = false
    /// Panes are on their way to where `fit` wants them.
    private(set) var isMoving = false
    /// The width the panes were last chosen for.
    private var width: CGFloat = 0
    private var sidebarWidth: CGFloat?
    private var agentWidth: CGFloat?

    init(
        sidebar: NSViewController, foot: NSSplitViewItemAccessoryViewController,
        content: NSViewController, top: [NSSplitViewItemAccessoryViewController] = [],
        agent: NSViewController, fit: PaneFit = PaneFit()
    ) {
        self.fit = fit
        sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = PaneFit.sidebar.lowerBound
        sidebarItem.maximumThickness = PaneFit.sidebar.upperBound
        sidebarItem.addBottomAlignedAccessoryViewController(foot)
        agentItem = NSSplitViewItem(inspectorWithViewController: agent)
        agentItem.minimumThickness = PaneFit.agent.lowerBound
        agentItem.maximumThickness = PaneFit.agent.upperBound
        agentItem.isCollapsed = true
        super.init(nibName: nil, bundle: nil)
        let contentItem = NSSplitViewItem(viewController: content)
        contentItem.minimumThickness = PaneFit.leastContent
        top.forEach(contentItem.addTopAlignedAccessoryViewController)
        // The page takes what a wider window gives.
        contentItem.holdingPriority = .defaultLow - 1
        for item in [sidebarItem, agentItem] {
            // `PaneFit` does this, in its order.
            item.canCollapseFromWindowResize = false
            item.collapseBehavior = .preferResizingSiblingsWithFixedSplitView
        }
        splitViewItems = [sidebarItem, contentItem, agentItem]
        // A wide sidebar narrows before the content does. Weaker than the drag of a window's edge.
        let room = content.view.widthAnchor.constraint(
            greaterThanOrEqualToConstant: PaneFit.content)
        room.priority = .windowSizeStayPut - 10
        room.isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    var showsSidebar: Bool { !sidebarItem.isCollapsed }
    var showsAgent: Bool { !agentItem.isCollapsed }

    /// The width to save. A sidebar that is hidden has the one it had.
    var savedSidebarWidth: CGFloat? {
        showsSidebar ? sidebarItem.viewController.view.frame.width : sidebarWidth
    }

    /// The same for the agent's pane, nil where it was never open.
    var savedAgentWidth: CGFloat? {
        showsAgent ? agentItem.viewController.view.frame.width : agentWidth
    }

    /// Each pane is shown for a moment to take its width: one that is hidden then has it when it
    /// comes back.
    func restore(_ fit: PaneFit, sidebarWidth: CGFloat?, agentWidth: CGFloat? = nil) {
        let sidebarWidth = sidebarWidth ?? PaneFit.usualSidebar
        isApplying = true
        if let agentWidth {
            sidebarItem.isCollapsed = true
            agentItem.isCollapsed = false
            view.layoutSubtreeIfNeeded()
            // The divider before this pane may or may not take room of its own.
            var edge = splitView.bounds.width - agentWidth
            splitView.setPosition(edge, ofDividerAt: 1)
            edge += agentItem.viewController.view.frame.width - agentWidth
            splitView.setPosition(edge, ofDividerAt: 1)
        }
        agentItem.isCollapsed = true
        sidebarItem.isCollapsed = false
        view.layoutSubtreeIfNeeded()
        splitView.setPosition(sidebarWidth, ofDividerAt: 0)
        // A sidebar that floats, as on macOS 26, ends short of its divider. Without the rest it
        // would lose that much at every quit.
        let rest = sidebarWidth - sidebarItem.viewController.view.frame.width
        splitView.setPosition(sidebarWidth + rest, ofDividerAt: 0)
        isApplying = false
        self.sidebarWidth = sidebarWidth
        self.agentWidth = agentWidth
        self.fit = fit
        apply(width: view.frame.width, animated: false)
    }

    /// Called before the window takes a new width, so that a pane never stands in its way.
    func prepare(for width: CGFloat) {
        fit.resized(to: width)
        apply(width: width, animated: false)
    }

    // The toolbar's button and the standard menu item send this.
    override func toggleSidebar(_ sender: Any?) {
        fit.toggleSidebar(in: view.frame.width)
        apply(width: view.frame.width, animated: true)
    }

    func toggleAgent() {
        fit.toggleAgent(in: view.frame.width)
        apply(width: view.frame.width, animated: true)
    }

    /// The next pane to hide or show, or nil. The one that goes makes room for the one that comes.
    private var nextChange: (item: NSSplitViewItem, shown: Bool)? {
        let panes = fit.panes(in: width)
        return [(sidebarItem, panes.sidebar), (agentItem, panes.agent)]
            .filter { $0.0.isCollapsed == $0.1 }
            .min { !$0.1 && $1.1 }
    }

    private func apply(width: CGFloat, animated: Bool) {
        self.width = width
        // The steps on their way look at the new width themselves.
        if isMoving { return }
        // An animation only gets on where there is a display to show it: with the display asleep it
        // would leave the panes on their way.
        if animated, view.window?.occlusionState.contains(.visible) == true { return move() }
        isApplying = true
        for _ in splitViewItems {
            if let (item, shown) = nextChange { set(item, shown) }
        }
        isApplying = false
        onChange()
    }

    /// One pane after the other. Where the second starts before the first is gone, macOS 26 finds
    /// no room for it and widens the window.
    private func move(steps: Int = 6) {
        // More than two only where the window is resized meanwhile.
        guard steps > 0, let (item, shown) = nextChange else {
            isMoving = false
            return onChange()
        }
        isMoving = true
        NSAnimationContext.runAnimationGroup { context in
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { context.duration = 0 }
            set(item, shown, animated: true)
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.move(steps: steps - 1) }
        }
    }

    private func set(_ item: NSSplitViewItem, _ shown: Bool, animated: Bool = false) {
        if !shown {
            let width = item.viewController.view.frame.width
            if item === sidebarItem { sidebarWidth = width } else { agentWidth = width }
        }
        (animated ? item.animator() : item).isCollapsed = !shown
    }

    override func splitViewDidResizeSubviews(_ notification: Notification) {
        super.splitViewDidResizeSubviews(notification)
        guard !isApplying, !isMoving, isViewLoaded, view.window != nil else { return }
        // At the width it had, only a divider that was dragged to the edge or back from it shows
        // or hides a pane.
        if view.frame.width == width {
            let expected = fit.panes(in: width)
            if expected.sidebar != showsSidebar { fit.toggleSidebar(in: width) }
            if expected.agent != showsAgent { fit.toggleAgent(in: width) }
        }
        onChange()
    }
}
