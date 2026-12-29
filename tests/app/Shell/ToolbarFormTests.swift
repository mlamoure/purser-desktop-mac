import AppKit
import Testing

@testable import PurserKit

/// What the toolbar's items are in its overflow menu, on every page, in a window that is never put
/// on the screen.
@MainActor @Suite(.serialized) struct ToolbarFormTests {
    private let home: PrintHarness
    private var window: MainWindowController { home.window }

    init() async throws { home = try await PrintHarness(rows: 60, scene: .investmentsTax) }

    /// The app's own items that show on the page in front.
    private var items: [NSToolbarItem] {
        window.window?.toolbar?.items.filter {
            !$0.itemIdentifier.rawValue.hasPrefix("NSToolbar") && !$0.isHidden
        } ?? []
    }

    /// A group shows its buttons one by one. A form of its own stops the app on macOS 26 as soon as
    /// the toolbar shows text only.
    private func parts(_ item: NSToolbarItem) -> [NSToolbarItem] {
        guard let group = item as? NSToolbarItemGroup else { return [item] }
        #expect(group.menuFormRepresentation?.submenu == nil, "\(group.label) has its own form")
        return group.subitems
    }

    private func choices(_ label: String) -> [NSMenuItem] {
        guard let menu = items.first(where: { $0.label == label })?.menuFormRepresentation?.submenu
        else { return [] }
        menu.delegate?.menuNeedsUpdate?(menu)
        return menu.items
    }

    private func choose(_ title: String, in label: String) throws {
        let item = try #require(choices(label).first { $0.title == title }, "\(title) in \(label)")
        let action = try #require(item.action)
        #expect(NSApp.sendAction(action, to: item.target, from: item))
    }

    private func chosen(_ label: String) -> [String] {
        choices(label).filter { $0.state == .on }.map(\.title)
    }

    private func doesSomething(_ item: NSMenuItem) -> Bool {
        item.isSeparatorItem || item.isSectionHeader || item.submenu != nil
            || (item.action != nil && item.target != nil)
    }

    @Test func everyItemOfEveryPageHasAForm() async throws {
        let taxable = try home.account("Taxable Brokerage")
        let routes: [Route] = [
            .overview, .attention, .transactions, .spending, .bills, .budgets, .investments,
            .accounts, .account(taxable, transaction: nil),
            .account(try home.account("Everyday Checking"), transaction: nil),
            .holding(account: taxable, symbol: "EXTM"),
            .selection(TransactionSelection(ids: ["none"])),
        ]
        #expect(Set(routes.map(\.kind)) == Set(PageRegistry.pages.keys), "a page is not looked at")
        var seen: Set<String> = []
        for route in routes {
            window.go(route)
            let page = try #require(window.page)
            // What a page has in the toolbar can wait for what it reads.
            if [.budgets, .investments, .spending].contains(route) {
                await home.wait("its filter") { page.toolbarFilter != nil && !page.views.isEmpty }
            }
            if route.kind == .account {
                await home.wait("its views") { !page.views.isEmpty }
            }
            for view in page.views.isEmpty ? [nil] : page.views.map(\.id) {
                if let view { window.showView(view) }
                window.pageChanged()
                for item in items.flatMap(parts) {
                    let name = "\(item.label) of \(route.kind) \(view ?? "")"
                    let form = try #require(item.menuFormRepresentation, "\(name) has no form")
                    // The system gives an item a form of its own, which does nothing here.
                    #expect(
                        form.submenu != nil || form.target is CommandCenter, "\(name) does nothing")
                    #expect(!form.title.isEmpty)
                    seen.insert(item.label)
                    guard form.submenu != nil else { continue }
                    let choices = choices(item.label)
                    #expect(!choices.isEmpty, "\(name) is empty")
                    #expect(choices.allSatisfy(doesSomething), "\(name) has a dead choice")
                }
            }
        }
        #expect(
            seen == [
                "Back", "Forward", "View", "Page Commands", "Filter", "Account Options", "Search",
                "Ask", "Agent",
            ])
    }

    @Test func aSwitchAndAFilterAreSubmenus() async throws {
        window.go(.investments)
        let page = try #require(window.page as? InvestmentsPage)
        await home.wait("the groups") { page.toolbarFilter != nil }
        window.pageChanged()
        #expect(chosen("View") == ["Holdings"] && chosen("Filter") == ["All Accounts"])
        try choose("Retirement Accounts", in: "Filter")
        #expect(page.choices.group == "retirement" && chosen("Filter") == ["Retirement Accounts"])
        try choose("All Accounts", in: "Filter")
        #expect(page.choices.group == nil)
        try choose("Tax", in: "View")
        #expect(page.currentView == "tax")
        let tax = try #require(page.current as? TaxController)
        await home.wait("the years") { tax.model.years.count > 1 }
        #expect(chosen("Filter") == ["All Accounts", "2026"])
        try choose("2025", in: "Filter")
        #expect(tax.model.chosenYear == 2025)

        window.go(.spending)
        let spending = try #require(window.page as? SpendingPage)
        try choose("Last Month", in: "Filter")
        #expect(spending.model.query.period == .lastMonth && chosen("Filter") == ["Last Month"])
        // The accounts are in the panel.
        #expect(choices("Filter").last?.identifier?.rawValue == CommandID.showFilter.rawValue)

        window.go(.budgets)
        let budgets = try #require(window.page as? BudgetsPage)
        await home.wait("the budget") { budgets.toolbarFilter != nil }
        window.pageChanged()
        let listed = budgets.model.listed.count
        #expect(chosen("Filter").count == 1 && listed > 0)
        try choose("Show Archived", in: "Filter")
        #expect(budgets.model.showsArchived && chosen("Filter").contains("Show Archived"))
    }

    /// A filter of more than a few choices opens its panel.
    @Test func aPanelIsACommand() throws {
        for route in [Route.transactions, .accounts, .attention] {
            window.go(route)
            let form = items.first { $0.label == "Filter" }?.menuFormRepresentation
            #expect(form?.submenu == nil && form?.identifier?.rawValue == "showFilter", "\(route)")
        }
    }
}
