import AppKit
import Testing

@testable import PurserKit

/// The page with the recorded household, in a window that is never put on screen.
@MainActor @Suite struct BillsPageTests {
    private final class Asked: Navigator {
        var routes: [Route] = []
        func go(_ route: Route) { routes.append(route) }
        func openInNewWindow(_ route: Route) {}
        func openInNewTab(_ route: Route) {}
        func search(for text: String) {}
        func pageChanged() {}
    }

    private let session: AppSession
    private let asked = Asked()
    private let page: BillsPage
    private let window: NSWindow

    init() async {
        session = AppSession(
            options: LaunchOptions(environment: ["PURSER_SYNTHETIC": "1"]), openURL: { _ in })
        session.start()
        _ = await happens { [session] in session.client != nil && session.today != nil }
        // Not the columns that an earlier run left.
        session.preferences.removeObject(forKey: "table.bills")
        page = BillsPage(route: .bills, context: PageContext(session: session, navigator: asked))
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 900), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentViewController = page
        window.setContentSize(NSSize(width: 1000, height: 900))
        window.layoutIfNeeded()
        window.makeFirstResponder(page.table.table)
    }

    private func wait(_ what: Comment, until isTrue: () -> Bool) async {
        #expect(await happens(isTrue), what)
    }

    private func schedule(_ name: String) throws -> BillsRow {
        try #require(
            page.model.rows.flatMap { $0.children ?? [] }.first { $0.cells.name == name })
    }

    private func select(_ row: BillsRow) throws {
        let node = try #require(page.table.node(row.id))
        let line = try #require(page.table.tableRow(of: node))
        page.table.table.selectRowIndexes([line], byExtendingSelection: false)
    }

    @Test func aNewScheduleIsSelectedAndHasTheKeyboard() async throws {
        await wait("the schedules are listed") { !page.model.rows.isEmpty }
        window.makeFirstResponder(nil)
        let row = try #require(page.model.rows.last?.children?.first)
        page.select(made: try #require(row.schedule).schedule.id)
        #expect(page.current?.schedule?.schedule.id == row.schedule?.schedule.id)
        #expect(window.firstResponder === page.table.table)
    }

    @Test func accountsStartOpenAndStayClosed() async throws {
        await wait("the schedules are listed") { !page.model.rows.isEmpty }
        #expect(page.model.rows.allSatisfy { page.table.openPaths.contains([$0.id]) })
        let account = try #require(page.model.rows.first)
        let node = try #require(page.table.node(account.id))
        page.table.outline?.collapseItem(node)
        page.model.onChange()
        #expect(!page.table.openPaths.contains([account.id]))
        #expect(page.currentView == "active")
        #expect(page.views.map(\.title) == ["Active", "Paused", "Ended", "All"])
    }

    @Test func aScheduleOffersWhatItsStatusAllows() async throws {
        await wait("the schedules are listed") { !page.model.rows.isEmpty }
        let row = try schedule("City Power & Light")
        try select(row)
        #expect(page.commandTitle(.editTransaction) == "Edit…")
        #expect(page.canPerform(.editTransaction) && page.canPerform(.pauseSchedule))
        #expect(!page.canPerform(.resumeSchedule) && !page.canPerform(.enterOccurrence))
        #expect(
            page.menu(for: [row])?.items.map(\.title) == [
                "Show Occurrences", "", "Edit…", "Pause", "End…", "", "View Forecast",
            ])
        page.currentView = "ended"
        await wait("the ended ones are listed") {
            page.model.rows.contains { $0.children?.first?.cells.name == "Example Magazine" }
        }
        let ended = try schedule("Example Magazine")
        #expect(!page.canPerform(.editTransaction, on: ended))
        #expect(!page.canPerform(.pauseSchedule, on: ended))
    }

    @Test func anOpenScheduleShowsItsOccurrences() async throws {
        await wait("the schedules are listed") { !page.model.rows.isEmpty }
        let row = try schedule("City Power & Light")
        try select(row)
        page.perform(.showOccurrences)
        #expect(page.commandTitle(.showOccurrences) == "Hide Occurrences")
        await wait("its occurrences are in the outline") {
            guard let node = page.table.node(row.id), let outline = page.table.outline
            else { return false }
            return outline.numberOfChildren(ofItem: node) > 1
        }
        let occurrence = try #require(
            try schedule("City Power & Light").children?.first {
                $0.occurrence?.isExpected == true
            })
        try select(occurrence)
        #expect(page.canPerform(.enterOccurrence) && page.canPerform(.skipOccurrence))
        #expect(!page.canPerform(.recordStatement), "it pays no card")
        #expect(page.agentAnchor?.label.hasPrefix("Scheduled item · City Power & Light · ") == true)
        page.perform(.overrideOccurrence)
        let line = page.table.table.selectedRow
        let cell =
            page.table.table.view(
                atColumn: page.table.table.column(withIdentifier: .init("amount")), row: line,
                makeIfNecessary: true) as? TableCellView
        #expect(cell?.subviews.contains { $0 is AmountField } == true)
    }

    /// Its amount is what is scheduled, so an emptied field must not keep it without a word.
    @Test func anEmptiedAmountIsNoOverride() async throws {
        await wait("the schedules are listed") { !page.model.rows.isEmpty }
        let row = try schedule("City Power & Light")
        try select(row)
        page.perform(.showOccurrences)
        await wait("its occurrences are listed") {
            (try? schedule("City Power & Light"))?.children?.contains {
                $0.occurrence?.isExpected == true && $0.money != nil
            } == true
        }
        let occurrence = try #require(
            try schedule("City Power & Light").children?.first {
                $0.occurrence?.isExpected == true && $0.money != nil
            })
        let editors = try #require(page.overrideEditors(occurrence))
        let amount = try #require(editors.cells["amount"] as? AmountField)
        amount.value = nil
        await #expect(throws: FieldProblem.self) { try await editors.save() }
    }

    @Test func aNewPageOpensAsTheOldOneWas() async throws {
        await wait("the schedules are listed") { !page.model.rows.isEmpty }
        let row = try schedule("City Power & Light")
        try select(row)
        page.perform(.showOccurrences)
        let state = try #require(page.saveState())
        let other = BillsPage(
            route: .bills, context: PageContext(session: session, navigator: asked))
        other.restoreState(state)
        window.contentViewController = other
        window.layoutIfNeeded()
        await wait("the same row is selected and open") {
            other.table.selection.map(\.id) == [row.id] && other.isOpen(row)
        }
    }

    @Test func theLinkAndTheForecastGoThere() async throws {
        await wait("the schedules are listed") { !page.model.rows.isEmpty }
        let account = try #require(page.model.rows.first)
        page.perform(.viewForecast, on: account)
        #expect(asked.routes == [.register(account.accountID, RegisterFilters(), forecast: 30)])
    }

    /// Shows a page of another route in the window.
    private func open(_ route: Route, state: Data? = nil) -> BillsPage {
        let other = BillsPage(
            route: route, context: PageContext(session: session, navigator: asked))
        if let state { other.restoreState(state) }
        window.contentViewController = other
        window.layoutIfNeeded()
        return other
    }

    @Test func aRouteSelectsItsScheduleWhateverItsStatus() async throws {
        page.model.show(.ended)
        await wait("the ended ones are listed") { page.model.hasRead && !page.model.rows.isEmpty }
        let ended = try #require(page.model.rows.first?.children?.first?.schedule).schedule
        let other = open(.schedule(ended.id, occurrence: nil))
        await wait("it is selected") { other.current?.schedule?.schedule.id == ended.id }
        #expect(other.currentView == "all" && window.attachedSheet == nil)
        // It is no form to open, as on the web.
        let edited = open(.editSchedule(ended.id))
        await wait("it is selected") { edited.current?.schedule?.schedule.id == ended.id }
        #expect(window.attachedSheet == nil)
    }

    @Test func aRouteSelectsAnOccurrence() async throws {
        await wait("the schedules are listed") { !page.model.rows.isEmpty }
        let id = try #require(try schedule("City Power & Light").schedule).schedule.id
        let read = try await #require(session.client).get(
            .get("/schedules/\(id)"), as: ScheduleOccurrences.self)
        let day = try #require(read.live.last?.slot)
        let other = open(.schedule(id, occurrence: day.iso))
        await wait("the occurrence is selected") { other.current?.occurrence?.slot == day }
        // A day the schedule does not have leaves the schedule selected.
        let none = open(.schedule(id, occurrence: "1999-01-01"))
        await wait("it is open") { none.model.hasOccurrences(of: id) }
        #expect(none.current?.schedule?.schedule.id == id && none.current?.occurrence == nil)
    }

    @Test func theColumnsOfAMadeUpHouseholdAreNotThePersons() throws {
        #expect(session.preferences !== UserDefaults.standard)
        #expect(page.table.defaults === session.preferences)
    }
}
