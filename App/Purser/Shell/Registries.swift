import AppKit
import PurserKit

/// The pages, by the kind of route that opens them.
@MainActor enum PageRegistry {
    // Register a page here, one line each:
    static let pages: [Route.Kind: any Page.Type] = [
        .overview: OverviewPage.self,
        .account: AccountPage.self,
        .spending: SpendingPage.self,
        .transactions: TransactionsPage.self,
        .selection: SelectionPage.self,
        .bills: BillsPage.self,
        .budgets: BudgetsPage.self,
        .accounts: AccountsPage.self,
        .attention: AttentionPage.self,
        .investments: InvestmentsPage.self,
        .holding: HoldingPage.self,
    ]

    static func make(_ route: Route, _ context: PageContext) -> any Page {
        (pages[route.kind] ?? PlaceholderPage.self).init(route: route, context: context)
    }
}

/// The pane at the right of every window. It is the agent's.
@MainActor enum AgentPaneRegistry {
    // `page` gives the page in front, whose anchor a question starts from.
    static let make: ((PageContext, _ page: @escaping () -> (any Page)?) -> NSViewController)? = {
        AgentPane($0, $1)
    }
}

/// Windows that are not a page.
@MainActor enum WindowRegistry {
    /// Shows the Connect window at the step `session.connect` is at.
    static let showConnect: (AppSession) -> Void = { ConnectWindowController.show(session: $0) }

    /// Closes the Connect window once there is a sign-in.
    static let closeConnect: () -> Void = { ConnectWindowController.closeWhenDone() }

    /// Asks first.
    static let signOut: ((AppSession, NSWindow?) -> Void)? = {
        SignOut.confirmAndSignOut(session: $0, from: $1)
    }

    /// File › Import….
    static let showImport: ((AppSession) -> Void)? = { ImportWindowController.show(session: $0) }
}
