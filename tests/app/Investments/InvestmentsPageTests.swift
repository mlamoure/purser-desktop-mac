import AppKit
import Testing

@testable import PurserKit

/// The Investments page and the holdings of an account, in windows that are never on the screen.
@MainActor @Suite(.serialized) struct InvestmentsPageTests {
    private let home: InvestmentsHarness

    init() async throws { home = try await InvestmentsHarness() }

    private func holdings(_ page: InvestmentsPage) throws -> HoldingsController {
        try #require(page.current as? HoldingsController)
    }

    private func open(
        state: Data? = nil, size: NSSize = NSSize(width: 1000, height: 760)
    ) async throws -> (InvestmentsPage, HoldingsController) {
        let page = home.open(InvestmentsPage.self, .investments, state: state, size: size)
        let view = try holdings(page)
        await home.wait("the holdings") {
            view.table.rows.count > 0 && view.model.chart != nil
        }
        page.view.window?.layoutIfNeeded()
        return (page, view)
    }

    private func node(_ name: String, in table: HoldingsController.Table) throws -> Int {
        try #require(
            (0..<table.table.numberOfRows).first { table.row(atTableRow: $0)?.name == name })
    }

    private func toggle(_ name: String, in table: HoldingsController.Table) throws {
        let outline = try #require(table.outline)
        let item = outline.item(atRow: try node(name, in: table))
        outline.isItemExpanded(item) ? outline.collapseItem(item) : outline.expandItem(item)
    }

    @Test func everyAccountIsOpenAndTheTotalIsLast() async throws {
        let (page, view) = try await open()
        let names = home.names(view.table)
        #expect(page.pageTitle == "Investments" && page.pageSubtitle == "4 accounts")
        #expect(names.first == "Brokerage" && names.last == "Total")
        #expect(names.contains("Index Brokerage") && names.contains("EXTM"))
        #expect(page.toolbarFilter != nil)
        // One view is no choice; the others join when they are built.
        #expect(page.views.isEmpty == (InvestmentSlots.views().count == 1))
    }

    @Test func aFoldedAccountStaysFoldedInTheNextWindow() async throws {
        let (_, view) = try await open()
        try toggle("Index Brokerage", in: view.table)
        let left = home.names(view.table).count
        await home.wait("the fold is remembered") {
            home.session.preferences.stringArray(forKey: "holdings.folded")?.count == 1
        }
        let (_, next) = try await open()
        #expect(home.names(next.table).count == left)
        // What is searched is shown wherever it is, and the fold is still there after it.
        next.search("EXTM")
        await home.wait("what was found") {
            home.names(next.table).filter { $0 == "EXTM" }.count == 2
        }
        next.search("")
        await home.wait("the fold") { home.names(next.table).count == left }
    }

    @Test func aHoldingOpensToItsLotsAndClosesAgain() async throws {
        let (_, view) = try await open()
        let before = home.names(view.table)
        try toggle("EXCO", in: view.table)
        await home.wait("the lots") { home.names(view.table).count == before.count + 7 }
        #expect(!home.names(view.table).contains("Loading lots…"))
        try toggle("EXCO", in: view.table)
        #expect(home.names(view.table) == before)
    }

    @Test func aSetOfColumnsShowsThoseAndAsksForTheirFigures() async throws {
        let (_, view) = try await open()
        view.choose(.builtIn(.performance))
        #expect(view.shownColumns == Set(HoldingColumnSet.performance.columns))
        await home.wait("the period's figures") {
            view.model.rows.first?.children?.first?.children?.first?.cells[.yourReturn] != nil
        }
        await home.wait("the header") {
            view.table.table.tableColumn(withIdentifier: .init("vs_benchmark"))?.title == "vs SPY"
        }
        // The names make room: no figure is past the edge.
        let right = view.table.table.tableColumns.reduce(0.0) { $0 + ($1.isHidden ? 0 : $1.width) }
        #expect(right <= view.table.visibleWidth)
        // By the menus too.
        view.table.toggleColumn("weight")
        await home.wait("the choice of the person's own") {
            HoldingColumnSet.of(view.model.columns) == nil
        }
        view.choose(.builtIn(.simple))
        #expect(view.shownColumns == Set(HoldingColumnSet.simple.columns))
    }

    @Test func holdingsSortWithinTheirAccountAndCashStaysUnderThem() async throws {
        let (_, view) = try await open()
        let accounts = ["Index Brokerage", "Stock Plan", "Retirement Plan", "Roth IRA"]
        func plan() -> [String] {
            let names = home.names(view.table)
            let start = names.firstIndex(of: "Retirement Plan")! + 1
            return Array(names[start..<(start + 4)])
        }
        view.table.sort(by: "value")
        #expect(plan() == ["EXAMPLE 2050 TRUST", "EXTM", "EXBD", "Cash"])
        view.table.sort(by: "value")
        #expect(plan() == ["EXBD", "EXTM", "EXAMPLE 2050 TRUST", "Cash"])
        let names = home.names(view.table)
        #expect(names.filter(accounts.contains) == accounts && names.last == "Total")
    }

    @Test func returnLeadsToTheHoldingAndAsksAboutIt() async throws {
        let (page, view) = try await open()
        view.table.table.selectRowIndexes(
            [try node("EXCO", in: view.table)], byExtendingSelection: false)
        #expect(page.agentAnchor?.label == "Holding · EXCO in Stock Plan")
        view.open(try #require(view.current))
        #expect(home.went == [.holding(account: InvestmentsHarness.stock, symbol: "EXCO")])
        view.table.table.selectRowIndexes(
            [try node("Stock Plan", in: view.table)], byExtendingSelection: false)
        #expect(page.agentAnchor?.label == "Account · Stock Plan")
        // Investments is about every account: a position is changed on its own page.
        #expect(!page.canPerform(.addPosition) && !page.canPerform(.recordBuy))
    }

    @Test func thePageComesBackAsItWas() async throws {
        let (page, view) = try await open()
        try toggle("EXCO", in: view.table)
        await home.wait("the lots") { home.names(view.table).contains("Jun 14, 2025") }
        view.table.table.selectRowIndexes(
            [try node("EXBD", in: view.table)], byExtendingSelection: false)
        let state = try #require(page.saveState())
        #expect(!String(decoding: state, as: UTF8.self).contains("$"))
        let (_, next) = try await open(state: state)
        await home.wait("its lots") { home.names(next.table).contains("Jun 14, 2025") }
    }

    @Test func eachWindowKeepsItsOwnChoices() async throws {
        let (page, _) = try await open()
        page.choices.group = "retirement"
        page.choices.period = .month
        page.choices.asOf = LedgerDay("2026-11-02")
        let state = try #require(page.saveState())
        page.choices.group = nil
        page.choices.period = .year
        let next = home.open(InvestmentsPage.self, .investments, state: state)
        #expect(next.choices.group == "retirement" && next.choices.period == .month)
        #expect(next.choices.asOf == LedgerDay("2026-11-02"))
        // What was only brought back is not what a new page opens with.
        #expect(InvestmentChoices(preferences: home.session.preferences).group == nil)
    }

    @Test func theSmallestWindowShowsHoldings() async throws {
        let (_, view) = try await open(size: NSSize(width: 560, height: 480))
        await home.wait("some rows") { view.table.scrollView.frame.height > 90 }
    }

    // MARK: On an account's page

    private func account(_ route: Route, state: Data? = nil) async throws -> AccountPage {
        let page = home.open(AccountPage.self, route, state: state)
        await home.wait("the account") { page.views.count > RegisterView.allCases.count }
        return page
    }

    @Test func aBrokerageAccountOpensOnItsHoldings() async throws {
        let page = try await account(.account(InvestmentsHarness.ira, transaction: nil))
        #expect(page.currentView == "holdings")
        let view = try #require(page.shownOwnView as? HoldingsController)
        await home.wait("the holdings") {
            home.names(view.table).suffix(3) == ["Cash", "Sold holdings", "Total"]
                && view.model.canEdit
        }
        #expect(page.toolbarCommands == [.addPosition] && page.canPerform(.addPosition))
        #expect(!page.canPerform(.setQuantity) && !page.canPerform(.showVoided))
        view.table.table.selectRowIndexes(
            [try node("EXIN", in: view.table)], byExtendingSelection: false)
        for command in [CommandID.setQuantity, .recordBuy, .recordSplit] {
            #expect(page.canPerform(command))
        }
        #expect(!page.canPerform(.closePosition))
        try toggle("Sold holdings", in: view.table)
        view.table.table.selectRowIndexes(
            [try node("EXSD", in: view.table)], byExtendingSelection: false)
        #expect(page.canPerform(.closePosition) && !page.canPerform(.recordSplit))
        // The register is a segment further, with its own commands.
        page.currentView = RegisterView.all.rawValue
        #expect(page.shownOwnView == nil && page.canPerform(.showVoided))
        #expect(page.toolbarCommands.isEmpty)
        let state = try #require(page.saveState())
        let next = try await account(
            .account(InvestmentsHarness.ira, transaction: nil), state: state)
        #expect(next.shownOwnView == nil)
    }

    @Test func aBanksHoldingsAreNotChangedHere() async throws {
        let page = try await account(.account(InvestmentsHarness.plan, transaction: nil))
        let view = try #require(page.shownOwnView as? HoldingsController)
        await home.wait("the holdings") { view.table.rows.count > 0 }
        view.table.table.selectRowIndexes(
            [try node("EXTM", in: view.table)], byExtendingSelection: false)
        for command in [CommandID.addPosition, .setQuantity, .recordBuy, .closePosition] {
            #expect(!page.canPerform(command))
        }
    }

    @Test func aLinkToATransactionOpensTheRegister() async throws {
        let page = try await account(
            .register(InvestmentsHarness.ira, RegisterFilters(), forecast: nil))
        #expect(page.shownOwnView == nil)
    }

    /// Nothing is cut off in the smallest window, and nothing has to be scrolled to.
    @Test func everySetFitsTheSmallestWindow() async throws {
        let (page, view) = try await open(size: NSSize(width: 621, height: 508))
        for set in HoldingColumnSet.allCases {
            view.choose(.builtIn(set))
            await home.wait("the figures of \(set)") { !view.model.isStale }
            page.view.window?.layoutIfNeeded()
            let room = view.table.visibleWidth
            #expect(view.table.table.frame.width <= room, "\(set)")
            #expect(home.cutFigures(in: view.table.table) == [], "\(set)")
            let name = view.table.table.tableColumn(withIdentifier: .init(HoldingsColumns.name))
            #expect(try #require(name).width >= 110, "\(set)")
        }
    }

    /// Every row follows the columns when the window's width changes, the headings too.
    @Test func theColumnsFollowTheWindow() async throws {
        for set in HoldingColumnSet.allCases {
            let (page, view) = try await open(size: NSSize(width: 921, height: 700))
            view.choose(.builtIn(set))
            await home.wait("the figures of \(set)") { !view.model.isStale }
            let window = try #require(page.view.window)
            let table = view.table.table
            // Its bar takes room from the columns, and is there only while the rows need it.
            view.table.scrollView.scrollerStyle = .legacy
            for (width, height) in [
                (921.0, 1300.0), (921, 700), (621, 508), (921, 1300), (1400, 700), (621, 700),
            ] {
                window.setContentSize(NSSize(width: width, height: height))
                window.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(50))
                window.layoutIfNeeded()
                let room = view.table.visibleWidth
                #expect(abs(table.frame.width - room) <= 1, "\(set) at \(width)")
                #expect(home.cutFigures(in: table) == [], "\(set) at \(width)")
                #expect(home.strayCells(in: table) == [], "\(set) at \(width)")
            }
        }
    }

    /// The account's own menu works while its holdings are in front, and so does what it answers.
    @Test func whatAReconcileDidIsSaidAboveTheHoldings() async throws {
        let page = home.open(
            AccountPage.self, .account(InvestmentsHarness.ira, transaction: nil))
        await home.wait("the holdings") {
            ((page.shownOwnView as? HoldingsController)?.table.rows.count ?? 0) > 0
        }
        let view = try #require(page.shownOwnView as? HoldingsController)
        page.view.window?.layoutIfNeeded()
        let top = view.table.view.frame.maxY
        AccountFacts.of(home.session).say("Reconciled.", of: InvestmentsHarness.ira)
        await home.wait("the line above the holdings") {
            page.view.window?.layoutIfNeeded()
            return view.table.view.frame.maxY < top
        }
    }

    /// As when a person drags the window's edge.
    @Test func noScrollBarStaysAfterADrag() async throws {
        let (page, view) = try await open(size: NSSize(width: 921, height: 700))
        view.table.scrollView.scrollerStyle = .legacy
        let window = try #require(page.view.window)
        for (from, to) in [(0.0, 1.0), (1, 0), (0, 1)] {
            for step in 0...40 {
                let part = from + (to - from) * Double(step) / 40
                window.setContentSize(NSSize(width: 921 - 300 * part, height: 700 - 192 * part))
                window.layoutIfNeeded()
                if step.isMultiple(of: 5) { try await Task.sleep(for: .milliseconds(5)) }
            }
            try await Task.sleep(for: .milliseconds(200))
            window.layoutIfNeeded()
            let room = view.table.visibleWidth
            #expect(abs(view.table.table.frame.width - room) <= 1, "\(from) to \(to)")
        }
    }

    /// Closing rows can take the bar away, and opening them brings it back.
    @Test func theColumnsFollowTheBarOfFoldedRows() async throws {
        let (page, view) = try await open(size: NSSize(width: 621, height: 620))
        view.table.scrollView.scrollerStyle = .legacy
        let window = try #require(page.view.window)
        let outline = try #require(view.table.table as? NSOutlineView)
        var rooms: Set<CGFloat> = []
        for isOpen in [true, false, true] {
            if isOpen {
                outline.expandItem(nil, expandChildren: true)
            } else {
                outline.collapseItem(nil, collapseChildren: true)
            }
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(200))
            window.layoutIfNeeded()
            rooms.insert(view.table.visibleWidth)
            #expect(
                abs(outline.frame.width - view.table.visibleWidth) <= 1, "open: \(isOpen)")
        }
        #expect(rooms.count == 2)
    }
}
