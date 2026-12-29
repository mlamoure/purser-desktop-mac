import AppKit
import PurserKit

/// What a search is of, under the toolbar for as long as one is typed: the account, or all of them.
final class SearchScopeBar: NSSplitViewItemAccessoryViewController {
    var onChoose: (_ everyAccount: Bool) -> Void = { _ in }
    private let choices = NSSegmentedControl(
        labels: ["This Account", "Every Account"], trackingMode: .selectOne, target: nil,
        action: nil)

    override func loadView() {
        let view = NSView()
        choices.target = self
        choices.action = #selector(choose)
        choices.controlSize = .small
        choices.setAccessibilityLabel("Search in")
        choices.setAccessibilityIdentifier("search.scope")
        choices.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(choices)
        NSLayoutConstraint.activate([
            choices.topAnchor.constraint(equalTo: view.topAnchor, constant: 4),
            choices.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -6),
            choices.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
        ])
        self.view = view
    }

    /// Nil hides it.
    func show(everyAccount: Bool?) {
        loadViewIfNeeded()
        let isAway = everyAccount == nil
        if isHidden != isAway { isHidden = isAway }
        // The room is gone, but VoiceOver would still find what is in it.
        view.isHidden = isAway
        if let everyAccount { choices.selectedSegment = everyAccount ? 1 : 0 }
    }

    @objc private func choose() { onChoose(choices.selectedSegment == 1) }
}

extension MainWindowController {
    /// The account whose search can be widened to every account, or was.
    private var scopeAccount: Route? {
        if case .account(let id, _) = route { return .account(id, transaction: nil) }
        return history.current.scope
    }

    func refreshScope() {
        let isSearching = page != nil && toolbar.searchText.contains { !$0.isWhitespace }
        let isOffered = isSearching && scopeAccount != nil
        scopeBar.show(everyAccount: isOffered ? route.kind == .transactions : nil)
    }

    /// The person typed in the search field.
    func searched(_ text: String) {
        // The rows of a link are few, and say what they are: a search is of every account.
        if route.kind == .selection, !text.isEmpty {
            searchEveryAccount()
            history.back.last?.search = ""
            return
        }
        page?.search(text)
        refreshScope()
    }

    func search(everyAccount: Bool) {
        if everyAccount { return searchEveryAccount() }
        guard route.kind == .transactions, let account = history.current.scope else { return }
        let text = toolbar.searchText
        // Usually it is the page before this one, as it was left.
        if history.back.last?.route.sidebarRoute == account {
            perform(.goBack)
        } else {
            go(account)
        }
        search(for: text)
    }

    /// Transactions, with what the field holds searched for there.
    func searchEveryAccount() {
        if route.kind == .transactions { return }
        let account = scopeAccount
        go(
            .transactions(
                matching: TransactionFilters(rows: RegisterFilters(search: toolbar.searchText))))
        history.current.scope = account
        refreshScope()
    }

    // MARK: Go To…

    func showGoTo() {
        if let goToPanel, goToPanel.isVisible { return goToPanel.close() }
        guard let window else { return }
        let routes = history.back.reversed().map(\.route) + history.forward.map(\.route)
        guard
            let model = GoToModel(
                session: session, recent: routes.filter { $0.sidebarRoute != route.sidebarRoute })
        else { return }
        let panel = GoToPanel(model: model) { [weak self] route, inTab in
            guard let self else { return }
            if inTab { return openInNewTab(route) }
            go(route)
            focusPage()
        }
        goToPanel = panel
        panel.show(over: window)
    }

    /// The keyboard goes to the page's table: what had it before may be gone with the last page.
    private func focusPage() {
        guard let page, let window else { return }
        let table = Self.table(in: page.view)
        window.makeFirstResponder(table ?? page.view)
    }
}
