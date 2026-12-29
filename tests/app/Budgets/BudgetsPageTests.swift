import AppKit
import Testing

@testable import PurserKit

/// The page with the recorded household, in a window that is never put on screen.
@MainActor @Suite struct BudgetsPageTests {
    private final class Asked: Navigator {
        func go(_ route: Route) {}
        func openInNewWindow(_ route: Route) {}
        func openInNewTab(_ route: Route) {}
        func search(for text: String) {}
        func pageChanged() {}
    }

    private static let archived = "00000000-0000-4000-8000-00000000b003"

    private let session: AppSession
    private let window: NSWindow

    init() async {
        session = AppSession(
            options: LaunchOptions(environment: ["PURSER_SYNTHETIC": "1"]), openURL: { _ in })
        session.start()
        for _ in 0..<500 where session.client == nil || session.today == nil {
            try? await Task.sleep(for: .milliseconds(10))
        }
        // Not the columns that an earlier run left.
        session.preferences.removeObject(forKey: "table.budgets")
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 900), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
    }

    private func open(_ route: Route = .budgets, state: Data? = nil) async -> BudgetsPage {
        let page = BudgetsPage(
            route: route, context: PageContext(session: session, navigator: Asked()))
        if let state { page.restoreState(state) }
        window.contentViewController = page
        window.setContentSize(NSSize(width: 1000, height: 900))
        window.layoutIfNeeded()
        window.makeFirstResponder(page.table.table)
        await wait("the lines are listed") {
            page.model.isCurrent && !page.model.categories.isEmpty && page.table.rows.count > 0
        }
        return page
    }

    private func wait(_ what: Comment, until isTrue: () -> Bool) async {
        for _ in 0..<500 where !isTrue() { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(isTrue(), what)
    }

    private func select(_ name: String, on page: BudgetsPage) throws {
        let row = try #require(shown(page).first { $0.name == name })
        page.table.select(row.id, scroll: true)
        #expect(page.current?.name == name)
    }

    private func shown(_ page: BudgetsPage) -> [BudgetRow] {
        (0..<page.table.table.numberOfRows).compactMap(page.table.row(atTableRow:))
    }

    private func field(on page: BudgetsPage) -> AmountField? {
        let table = page.table.table
        let column = table.column(withIdentifier: .init("budget"))
        for row in 0..<table.numberOfRows {
            let cell = table.view(atColumn: column, row: row, makeIfNecessary: true)
            if let field = cell?.subviews.first(where: { $0 is AmountField }) {
                return field as? AmountField
            }
        }
        return nil
    }

    @Test func everythingIsOpenAndAClosedSectionStaysClosed() async throws {
        let page = await open()
        #expect(shown(page).filter { $0.line != nil }.count == page.model.lines.count)
        #expect(page.table.rowCount == page.model.lines.count)
        let node = try #require(page.table.node("income"))
        page.table.outline?.collapseItem(node)
        page.model.onChange()
        #expect(!page.table.openPaths.contains(["income"]))
        #expect(page.views.map(\.title) == ["Month", "Year"])
        #expect(page.pageSubtitle?.hasPrefix("Started October 2026 · ") == true)
    }

    @Test func aLineOffersItsCommandsAndATotalNone() async throws {
        let page = await open()
        try select("Groceries", on: page)
        #expect(page.canPerform(.editTransaction) && page.canPerform(.delete))
        #expect(page.canPerform(.seasonalAmounts))
        #expect(
            page.menu(for: [try #require(page.current)])?.items.map(\.title) == [
                "Edit Amount", "Seasonal Amounts…", "", "Delete Line…",
            ])
        #expect(page.agentAnchor?.label == "Budget line · Groceries · 2026-12")
        try select("Utilities", on: page)
        #expect(!page.canPerform(.seasonalAmounts), "a yearly line")
        for name in ["Total spending", "Not in this budget"] {
            try select(name, on: page)
            #expect(!page.canPerform(.delete) && !page.canPerform(.editTransaction))
        }
    }

    @Test func theActiveBudgetIsNotDeleted() async throws {
        let page = await open()
        #expect(!page.canPerform(.deleteBudget))
        #expect(page.commandStatus(.deleteBudget)?.reason == BudgetWords.activeStays)
        #expect(!page.canPerform(.activateBudget) && !page.canPerform(.restoreBudget))
        #expect(page.canPerform(.archiveBudget) && page.canPerform(.copyBudget))
    }

    @Test func anArchivedBudgetIsReadOnly() async throws {
        let page = await open(.budget(BudgetLink(budget: Self.archived)))
        #expect(page.model.budget?.isArchived == true)
        try select("Groceries", on: page)
        for command in [
            CommandID.editTransaction, .delete, .seasonalAmounts, .newBudgetLine, .copyBudget,
            .archiveBudget,
        ] { #expect(!page.canPerform(command), "\(command)") }
        #expect(page.canPerform(.restoreBudget) && page.canPerform(.deleteBudget))
    }

    @Test func thePeriodMovesAndComesBack() async throws {
        let page = await open()
        #expect(!page.canPerform(.currentPeriod))
        page.perform(.previousPeriod)
        #expect(page.model.view?.period == "2026-11")
        await wait("November") { page.model.isCurrent }
        page.currentView = "year"
        #expect(page.model.view?.period == "2026")
        #expect(page.commandTitle(.currentPeriod) == "This Year")
        page.perform(.nextPeriod)
        #expect(page.model.view?.period == "2027")
        page.perform(.currentPeriod)
        #expect(page.model.view?.period == "2026")
    }

    @Test func tabGoesPastAnAmountNobodyChanged() async throws {
        let page = await open()
        let lines = shown(page).filter { page.model.editable($0) != nil }
        #expect(lines.count > 3)
        page.table.select(lines[0].id, scroll: true)
        page.perform(.editTransaction)
        let first = try #require(field(on: page))
        #expect(first.accessibilityLabel()?.hasSuffix("budget for \(lines[0].name)") == true)
        let text = NSTextView()
        #expect(page.control(first, textView: text, doCommandBy: #selector(NSResponder.insertTab)))
        await wait("the next amount is open") { page.current?.id == lines[1].id }
        await wait("its field is there") { page.table.isEditing && field(on: page) !== first }
        let second = try #require(field(on: page))
        #expect(
            page.control(second, textView: text, doCommandBy: #selector(NSResponder.insertBacktab)))
        await wait("the first again") { page.current?.id == lines[0].id && page.table.isEditing }
    }

    @Test func anEmptyAmountStaysOpen() async throws {
        let page = await open()
        try select("Groceries", on: page)
        page.perform(.editTransaction)
        let amount = try #require(field(on: page))
        amount.value = nil
        page.table.saveEdit()
        await wait("the reason shows") {
            page.table.session?.problem.stringValue == "Enter an amount (0 or more)."
        }
        #expect(page.table.isEditing)
    }

    @Test func aNarrowWindowHasTheControlsInThePage() async throws {
        let page = await open()
        #expect(page.toolbarFilter != nil)
        window.setContentSize(NSSize(width: 620, height: 560))
        window.layoutIfNeeded()
        #expect(page.toolbarFilter == nil)
        window.setContentSize(NSSize(width: 1000, height: 900))
        window.layoutIfNeeded()
        #expect(page.toolbarFilter != nil)
    }

    /// The default window beside its sidebar: a long name leaves the toolbar no room.
    @Test func aLongNameHasTheControlsInThePage() {
        func isNarrow(_ name: String) -> Bool {
            let layout = BudgetsLayout()
            _ = layout.roomChanged(
                CGSize(width: 920, height: 700),
                budget: Budget(
                    id: "1", name: name, notes: nil, startsOn: LedgerDay("2026-10-01")!,
                    isActive: true, archivedAt: nil))
            return layout.isNarrow
        }
        #expect(!isNarrow("Demo budget"))
        #expect(isNarrow("A household budget for 2027"))
    }

    /// Its longest form, with what is wrong said too (#132). Under a toolbar the smallest window has
    /// 508 points for a sheet.
    @Test func theNewBudgetSheetFitsTheSmallestWindow() async throws {
        Spoken.start()
        let page = await open()
        window.setContentSize(NSSize(width: 900, height: 508))
        page.perform(.newBudget)
        await wait("the sheet") { window.attachedSheet != nil }
        let sheet = try #require(window.attachedSheet)
        // On the screen a sheet has no title bar.
        #expect((sheet.contentView?.frame.height ?? 0) <= 508)
        await wait("the suggestions") {
            sheet.layoutIfNeeded()
            return Spoken.texts(in: sheet.contentView).contains { $0.contains("categories ticked") }
        }
        func expectButtonsInside() throws {
            for name in ["Cancel", "Create Budget"] {
                let button = try #require(Spoken.frame(of: name, in: sheet.contentView), "\(name)")
                #expect(button.height > 10 && sheet.frame.contains(button), "\(name): \(button)")
            }
        }
        try expectButtonsInside()
        // Without a name it is refused.
        #expect(Spoken.press("Create Budget", in: sheet.contentView))
        await wait("what is wrong") {
            sheet.layoutIfNeeded()
            return Spoken.all(in: sheet.contentView).contains {
                $0.label == "Give the budget a name."
            }
        }
        try expectButtonsInside()
        window.endSheet(sheet)
    }

    @Test func aNewPageOpensAsTheOldOneWas() async throws {
        let page = await open()
        page.currentView = "year"
        await wait("the year") { page.model.isCurrent }
        page.perform(.toggleBalanceChart)
        try select("Groceries", on: page)
        let other = await open(state: page.saveState())
        #expect(other.model.view?.period == "2026")
        #expect(!other.showsChart)
        #expect(other.current?.name == "Groceries")
    }
}
