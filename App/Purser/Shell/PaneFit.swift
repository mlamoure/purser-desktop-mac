import CoreGraphics

/// Which panes a window has room for beside its content. When it is short the agent's pane gives
/// way first, then the sidebar, and each comes back when there is room again.
struct PaneFit: Equatable {
    static let sidebar: ClosedRange<CGFloat> = 200...360
    /// Room for an account's name and its balance.
    static let usualSidebar: CGFloat = 280
    static let agent: ClosedRange<CGFloat> = 280...460
    static let content: CGFloat = 600
    /// What the content is held to while the window is being resized. All three panes at their
    /// least fit the smallest window, so none of them stops the drag before it can give way.
    static let leastContent: CGFloat = 420

    /// What the person asked for. A pane that gave way is still wanted.
    private(set) var wantsSidebar = true
    private(set) var wantsAgent = false
    /// The agent's pane was opened where only one of the two fits, so it is the sidebar that waits.
    private var prefersAgent = false

    init(sidebar: Bool = true, agent: Bool = false) {
        wantsSidebar = sidebar
        wantsAgent = agent
    }

    /// The panes shown in a window of `width`.
    func panes(in width: CGFloat) -> (sidebar: Bool, agent: Bool) {
        let room = width - Self.content
        let sidebar = Self.sidebar.lowerBound
        let agent = Self.agent.lowerBound
        if !wantsSidebar || !wantsAgent || room >= sidebar + agent {
            return (wantsSidebar && room >= sidebar, wantsAgent && room >= agent)
        }
        return prefersAgent && room >= agent ? (false, true) : (room >= sidebar, false)
    }

    mutating func resized(to width: CGFloat) {
        if width - Self.content >= Self.sidebar.lowerBound + Self.agent.lowerBound {
            prefersAgent = false
        }
    }

    mutating func toggleSidebar(in width: CGFloat) {
        wantsSidebar = !panes(in: width).sidebar
        if wantsSidebar { prefersAgent = false }
        // Asked for by hand, so what it displaces is not coming back by itself.
        if wantsSidebar, !panes(in: width).agent { wantsAgent = false }
    }

    mutating func toggleAgent(in width: CGFloat) {
        wantsAgent = !panes(in: width).agent
        prefersAgent = wantsAgent
        resized(to: width)
    }
}
