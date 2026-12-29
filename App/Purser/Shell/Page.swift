import AppKit
import PurserKit

/// What a window shows beside its sidebar. A page is made when it is opened and has a server for
/// as long as it lives: a window without a connection shows no page.
@MainActor protocol Page: NSViewController, CommandHandling {
    init(route: Route, context: PageContext)

    /// The window's title, and the line under it.
    var pageTitle: String { get }
    var pageSubtitle: String? { get }

    /// The web's tabs: a switcher in the toolbar, and choices in the View menu. Empty for a page
    /// that has none.
    var views: [PageView] { get }
    var currentView: String? { get set }

    /// The page's own commands in the toolbar. They are in the menu bar too.
    var toolbarCommands: [CommandID] { get }

    /// The page's Filter button, beside its commands. Nil on a page without a filter.
    var toolbarFilter: NSView? { get }
    /// The same choices in a popover, for View › Filter….
    var filterPanel: NSViewController? { get }
    /// The same as a submenu, for a toolbar that has no room for it. Empty where the filter is more
    /// than a few choices: the menu then opens the panel.
    var filterMenu: [NSMenuItem] { get }

    /// What a question to the agent is about now.
    var agentAnchor: AgentAnchor? { get }
    /// The same for several selected rows, in their order. A page with one selection leaves it.
    var agentAnchors: [AgentAnchor] { get }

    /// Which rows the page lists, in the web's names, for a question about the page itself.
    var agentFilters: JSONValue? { get }

    /// The selection, scroll position, sort and the like. It is written to disk: ids and layout
    /// only, never a payee, an amount or a searched text.
    func saveState() -> Data?
    func restoreState(_ data: Data)

    /// What the toolbar's search field holds, as it is typed. Empty when it is cleared.
    func search(_ text: String)

    /// The menu of the search field: how to search here. Nil for a plain field.
    var searchMenu: NSMenu? { get }
}

extension Page {
    var searchMenu: NSMenu? { nil }
    var toolbarFilter: NSView? { nil }
    var filterPanel: NSViewController? { nil }
    var filterMenu: [NSMenuItem] { [] }
    var agentFilters: JSONValue? { nil }
    var agentAnchors: [AgentAnchor] { agentAnchor.map { [$0] } ?? [] }
}

struct PageView: Hashable, Identifiable {
    let id: String
    let title: String
}

@MainActor struct PageContext {
    let session: AppSession
    let navigator: any Navigator
}

/// How a page reaches the window it is in.
@MainActor protocol Navigator {
    func go(_ route: Route)
    func openInNewWindow(_ route: Route)
    /// Puts text in the search field and searches the page for it.
    func search(for text: String)
    func openInNewTab(_ route: Route)
    /// Call it when the title, the views, the toolbar's commands or the state to save changed.
    func pageChanged()
}
