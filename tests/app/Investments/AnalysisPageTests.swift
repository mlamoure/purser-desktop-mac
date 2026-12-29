import AppKit
import SwiftUI
import Testing

@testable import PurserKit

/// Performance and Allocation, in windows that are never on the screen.
@MainActor @Suite(.serialized) struct AnalysisPageTests {
    private let home: InvestmentsHarness

    init() async throws {
        home = try await InvestmentsHarness()
        InvestmentChoices(preferences: home.session.preferences).period = .threeMonths
    }

    private func open(_ view: String, size: NSSize = NSSize(width: 1000, height: 760))
        -> InvestmentsPage
    {
        let page = home.open(InvestmentsPage.self, .investments, size: size)
        page.currentView = view
        page.view.window?.layoutIfNeeded()
        return page
    }

    private func performance(size: NSSize = NSSize(width: 1000, height: 760)) async throws -> (
        InvestmentsPage, PerformanceController
    ) {
        let page = open("performance", size: size)
        let view = try #require(page.current as? PerformanceController)
        await home.wait("the period") {
            page.view.window?.layoutIfNeeded()
            return view.steps.table.table.numberOfRows > 0
                && view.breakdown.table.table.numberOfRows > 0
        }
        return (page, view)
    }

    private func allocation(size: NSSize = NSSize(width: 1000, height: 760)) async throws -> (
        InvestmentsPage, AllocationController
    ) {
        let page = open("allocation", size: size)
        let view = try #require(page.current as? AllocationController)
        await home.wait("the mix") {
            page.view.window?.layoutIfNeeded()
            return view.mix.table.table.numberOfRows > 0
                && view.location.table.table.numberOfRows > 0
        }
        return (page, view)
    }

    @Test func bothAreViewsOfInvestments() async throws {
        let (page, view) = try await performance()
        #expect(page.views.map(\.id).starts(with: ["holdings", "performance", "allocation"]))
        #expect(page.pageSubtitle == "4 accounts" && page.toolbarFilter != nil)
        #expect(view.agentFilters?["tab"]?.stringValue == "performance")
    }

    @Test(arguments: [NSSize(width: 1000, height: 760), NSSize(width: 640, height: 480)])
    func noFigureIsCut(size: NSSize) async throws {
        let (_, one) = try await performance(size: size)
        #expect(home.cutFigures(in: one.breakdown.table.table).isEmpty)
        #expect(home.cutFigures(in: one.steps.table.table).isEmpty)
        let (_, other) = try await allocation(size: size)
        #expect(home.cutFigures(in: other.mix.table.table).isEmpty)
        #expect(home.cutFigures(in: other.location.table.table).isEmpty)
    }

    @Test func anAccountOpensFromItsRow() async throws {
        let (_, view) = try await performance()
        let row = try #require(view.model.breakdown.first)
        view.breakdown.table.onOpen?(row)
        #expect(home.went == [try #require(row.route)])
        let menu = try #require(view.breakdown.table.rowMenu?([row]))
        #expect(menu.items.first?.title == "Open Account")
        #expect(view.breakdown.table.spoken?(row).contains("Value now $") == true)
    }

    @Test func theStepsStandInTheirOrder() async throws {
        let (_, view) = try await performance()
        let table = view.steps.table
        let shown = (0..<table.table.numberOfRows).compactMap { table.row(atTableRow: $0)?.id }
        #expect(shown == view.model.steps.map(\.id))
        #expect(shown.first == "start" && shown.last == "end")
    }

    /// A row that has no view is made for each question VoiceOver asks about it, and with it the page
    /// is laid out again.
    @Test func theRowsBelowTheWindowAreReadyToBeRead() async throws {
        let (page, view) = try await performance(size: NSSize(width: 1000, height: 480))
        func areReady(_ list: NSTableView) -> Bool {
            page.view.window?.layoutIfNeeded()
            return (0..<list.numberOfRows).allSatisfy {
                list.rowView(atRow: $0, makeIfNecessary: false) != nil
            }
        }
        let (steps, breakdown) = (view.steps.table.table, view.breakdown.table.table)
        await home.wait("every step") { areReady(steps) }
        await home.wait("every account") { areReady(breakdown) }
        // None of it is in sight, and what points at a row must know.
        #expect(breakdown.seenRect.intersection(breakdown.bounds).height < 4)
        #expect(breakdown.visibleRect == breakdown.bounds)
        view.model.grouping = .holding
        await home.wait("every holding") {
            view.breakdown.table.given == view.model.breakdown
                && view.model.breakdown.contains { $0.holding != nil || $0.route != nil }
                && breakdown.numberOfRows > 6 && areReady(breakdown)
        }
        // Share… opens beside what is in sight of the table, also for a row further down.
        breakdown.scrollToVisible(breakdown.rect(ofRow: 0))
        let last = breakdown.numberOfRows - 1
        #expect(!breakdown.rect(ofRow: last).intersects(breakdown.seenRect))
        let share = ShareRequest(
            RowsOffer("Rows") { _ in throw CancellationError() }, from: breakdown, row: last)
        #expect(breakdown.seenRect.insetBy(dx: -1, dy: -1).contains(share.place))
    }

    @Test func theNoticeGoesToAllocation() async throws {
        let (page, view) = try await performance()
        view.show(view: "allocation")
        #expect(page.currentView == "allocation" && page.current is AllocationController)
    }

    @Test func aClassOpensToItsHoldingsAndTheTableGrows() async throws {
        let (page, view) = try await allocation()
        let outline = try #require(view.mix.table.outline)
        let (rows, height) = (outline.numberOfRows, view.mix.table.view.frame.height)
        outline.expandItem(outline.item(atRow: 0))
        #expect(outline.numberOfRows > rows)
        await home.wait("the room for them") {
            page.view.window?.layoutIfNeeded()
            return view.mix.table.view.frame.height >= view.mix.table.fittedHeight
                && view.mix.table.view.frame.height > height
        }
    }

    @Test func onlyASelectedHoldingIsClassified() async throws {
        let (page, view) = try await allocation()
        #expect(page.canPerform(.setTarget) && !page.canPerform(.classifyHolding))
        let found = try #require(view.model.rows.first { $0.id == "unclassified" }?.children?.first)
        view.mix.table.select(found.id, scroll: true)
        page.view.window?.makeFirstResponder(view.mix.table.table)
        #expect(page.canPerform(.classifyHolding))
        #expect(page.agentAnchors.first?.label == "EXCO (unclassified)")
        #expect(
            view.mix.table.rowMenu?([found])?.items.map(\.title).contains("Classify Holding…")
                == true)
    }

    @Test func targetAndDriftShowOnlyWithATarget() async throws {
        let (page, view) = try await allocation()
        func shown() -> [String] {
            view.mix.table.table.tableColumns.filter { !$0.isHidden }.map(\.identifier.rawValue)
        }
        #expect(!shown().contains("drift"))
        let form = try #require(view.model.targetForm())
        form.shares = [.usStocks: "55", .internationalStocks: "25", .bonds: "15", .cash: "5"]
        try await form.save()
        await home.wait("the drift") {
            page.view.window?.layoutIfNeeded()
            return shown().contains("target") && shown().contains("drift")
        }
        // The cells too, which were there while their columns were hidden.
        func words(_ column: String) -> [String] {
            let table = view.mix.table.table
            let place = table.column(withIdentifier: NSUserInterfaceItemIdentifier(column))
            return (0..<table.numberOfRows).map {
                (table.view(atColumn: place, row: $0, makeIfNecessary: true) as? TableCellView)?
                    .text ?? "no cell"
            }
        }
        #expect(words("target").first == "55.0%")
        #expect(words("drift").first?.hasPrefix("-7.1 pts") == true)
        #expect(home.cutFigures(in: view.mix.table.table).isEmpty)
        let row = try #require(view.model.rows.first)
        #expect(view.mix.table.spoken?(row).contains("Drift minus 7.1 points, minus $") == true)
        #expect(page.view.window?.undoManager?.canUndo != true)
    }

    /// Nothing in either form reaches past the edges of its sheet, which takes the least width that
    /// the form says it needs.
    /// A class is chosen and saved with keys alone.
    @Test func returnSavesFromTheRadioButtons() async throws {
        let (page, view) = try await allocation()
        let found = view.model.rows.first { $0.id == "unclassified" }?.children?.first
        let held = try #require(found?.holding)
        let form = try #require(view.model.form(for: held))
        let window = try #require(page.view.window)
        var saves = 0
        MixSheet(form: form) { _ in saves += 1 }
            .environment(\.values, home.session.values).present(in: window)
        let sheet = try #require(window.attachedSheet)
        sheet.layoutIfNeeded()
        let first = try #require(
            sheet.contentView.flatMap { Self.controls(in: $0).first { $0 is RadioChoice } })
        #expect(sheet.makeFirstResponder(first))
        func press(_ characters: String, _ code: UInt16) throws {
            let event = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: sheet.windowNumber, context: nil, characters: characters,
                    charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
            sheet.sendEvent(event)
        }
        try press("\u{F701}", 125)
        #expect(form.choice == .all(MixForm.whole[1]) && sheet.firstResponder is RadioChoice)
        // Save is drawn as ready first.
        try await Task.sleep(for: .milliseconds(200))
        try press("\r", 36)
        await home.wait("the save") { saves == 1 && window.attachedSheet == nil }
    }

    @Test func everyFormFitsItsSheet() async throws {
        let (_, view) = try await allocation()
        let found = view.model.rows.first { $0.id == "unclassified" }?.children?.first
        let holding = try #require(found?.holding)
        let blend = try #require(view.model.form(for: holding))
        blend.choice = .blend
        for form in [try #require(view.model.targetForm()), blend] {
            let host = NSHostingView(
                rootView: MixSheet(form: form) { try await $0() }
                    .environment(\.values, home.session.values))
            let least = NSHostingController(rootView: host.rootView)
                .sizeThatFits(in: NSSize(width: 1, height: 2_000))
            host.frame.size = least
            host.layoutSubtreeIfNeeded()
            let controls = Self.controls(in: host)
            #expect(controls.count >= AssetClass.ofMixes.count, "\(form.title)")
            for control in controls {
                let frame = control.convert(control.bounds, to: host)
                #expect(
                    frame.minX >= 16 && frame.maxX <= least.width - 16,
                    "\(form.title) \(type(of: control)) \(frame) in \(least)")
            }
            #expect(host.fittingSize.width <= least.width, "\(host.fittingSize) in \(least)")
        }
    }

    private static func controls(in view: NSView) -> [NSView] {
        view.subviews.flatMap { $0 is NSControl ? [$0] : controls(in: $0) }
    }

    @Test func theChoicesOfAViewAreRemembered() async throws {
        let (page, view) = try await performance()
        view.model.mode = .growth
        view.model.grouping = .assetClass
        let state = try #require(page.saveState())
        let next = home.open(InvestmentsPage.self, .investments, state: state)
        let again = try #require(next.current as? PerformanceController)
        #expect(again.model.mode == .growth && again.model.grouping == .assetClass)
    }

    @Test func anAccountsPageHasThemToo() async throws {
        let page = home.open(
            AccountPage.self, .account(InvestmentsHarness.ira, transaction: nil))
        await home.wait("the views") { page.views.contains { $0.id == "allocation" } }
        page.currentView = "allocation"
        page.view.window?.layoutIfNeeded()
        #expect(page.currentView == "allocation")
    }
}
