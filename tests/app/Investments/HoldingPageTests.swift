import AppKit
import SwiftUI
import Testing

@testable import PurserKit

/// A holding's own page and the forms of a position, in windows that are never on the screen.
@MainActor @Suite(.serialized) struct HoldingPageTests {
    private let home: InvestmentsHarness

    init() async throws { home = try await InvestmentsHarness() }

    private func open(
        _ account: String, _ symbol: String, state: Data? = nil,
        size: NSSize = NSSize(width: 1000, height: 1400)
    ) async -> HoldingPage {
        let page = home.open(
            HoldingPage.self, .holding(account: account, symbol: symbol), state: state, size: size)
        await home.wait("the holding") { page.model.hasRead && !page.model.lotRows.isEmpty }
        page.view.window?.layoutIfNeeded()
        return page
    }

    @Test func itIsNamedByItsSymbolAndItsAccount() async {
        let page = await open(InvestmentsHarness.plan, "EXTM")
        #expect(page.pageTitle == "EXTM")
        #expect(page.pageSubtitle?.hasPrefix("Retirement Plan · from ") == true)
        #expect(page.agentAnchor?.label == "Holding · EXTM in Retirement Plan")
        await home.wait("the benchmark's name") {
            page.lists.lots.table.tableColumn(withIdentifier: .init("benchmark"))?.title
                == "S&P 500 (SPY)"
        }
        // The bank says what is held.
        for command in [CommandID.addPosition, .setQuantity, .recordBuy, .recordSplit] {
            #expect(!page.canPerform(command))
        }
        #expect(page.canPerform(.showClosedLots) && !page.isOn(.showClosedLots))
    }

    @Test func closedLotsAreListedAndOneIsVoidedFromTheMenu() async throws {
        let page = await open(InvestmentsHarness.plan, "EXTM")
        page.perform(.showClosedLots)
        await home.wait("the closed lots") { page.model.closedLotRows.count == 3 }
        #expect(page.isOn(.showClosedLots))
        #expect(!page.canPerform(.voidClosedLot))
        page.pointedAtClosedLot = page.model.closedLotRows.last?.id
        #expect(page.canPerform(.voidClosedLot))
        let state = try #require(page.saveState())
        let next = await open(InvestmentsHarness.plan, "EXTM", state: state)
        #expect(next.model.showsClosedLots)
    }

    @Test func theLotsTheSchedulesAndThePlaceComeBack() async throws {
        let size = NSSize(width: 1000, height: 420)
        let page = await open(InvestmentsHarness.plan, "EXTM", size: size)
        page.perform(.showClosedLots)
        await home.wait("the closed lots") { page.lists.closed.rows.count == 3 }
        let lot = try #require(page.model.lotRows.first)
        let closed = try #require(page.model.closedLotRows.first)
        page.lists.lots.select(lot.id, scroll: false)
        page.lists.closed.select(closed.id, scroll: false)
        page.lists.openSchedules = ["an-award"]
        page.scroll.y = 160
        let next = await open(
            InvestmentsHarness.plan, "EXTM", state: page.saveState(), size: size)
        await home.wait("its lots") {
            next.lists.lots.selection.map(\.id) == [lot.id]
                && next.lists.closed.selection.map(\.id) == [closed.id]
        }
        #expect(next.lists.openSchedules == ["an-award"])
        func scrollers(_ view: NSView) -> [NSScrollView] {
            [(view as? NSScrollView)].compactMap(\.self) + view.subviews.flatMap(scrollers)
        }
        // The outermost one is the page's.
        await home.wait("its place") {
            next.view.window?.layoutIfNeeded()
            return next.scroll.y == 160
                && scrollers(next.view).first?.contentView.bounds.minY == 160
        }
    }

    @Test func aHoldingEnteredInPurserTakesItsChanges() async {
        let page = await open(InvestmentsHarness.ira, "EXIN")
        await home.wait("what can be done") { page.canPerform(.recordBuy) }
        #expect(page.canPerform(.addPosition) && page.canPerform(.recordSplit))
        #expect(!page.canPerform(.closePosition))
    }

    @Test func theLotsAreReadOutWithTheirColumns() async {
        let page = await open(InvestmentsHarness.plan, "EXTM")
        let words = page.model.lotRows.first.flatMap { page.lists.lots.spoken?($0) } ?? ""
        #expect(words.hasPrefix("Acquired Jul 9, 2024"))
        #expect(words.contains("Shares 30") && words.contains("Unrealized gain +$3,220.50"))
    }

    /// A lot that an agent renamed, and shares that it added.
    @Test func whatChangedAMomentAgoSaysWhatItWas() async throws {
        Spoken.start()
        let backend = try #require(home.session.synthetic)
        let page = await open(InvestmentsHarness.plan, "EXTM")
        await home.wait("the rows") {
            page.lists.lots.rows.count == 5 && page.model.changes.shown != nil
        }
        // The rest of the page is there too, so that only the change could move it.
        await home.wait("the rest") {
            page.model.chart != nil && page.model.realizedGains != nil
                && !page.model.alsoHeldIn.isEmpty
        }
        page.view.window?.layoutIfNeeded()
        let height = page.view.fittingSize.height
        let lot = try #require(page.model.lotRows.first)
        let position = try #require(page.model.position?.id)
        let read = try #require(backend.handler(of: "/positions/{id}/lots"))
        backend.answer("/positions/{id}/lots") { request in
            let answer = try read(request)
            guard case .object(var page) = try answer.decode(JSONValue.self),
                case .object(var held)? = page["position"], case .array(var all)? = page["lots"],
                case .object(var first)? = all.first
            else { return answer }
            (held["quantity"], first["plan"]) = ("61.0000", "Renamed")
            all[0] = .object(first)
            (page["position"], page["lots"]) = (.object(held), .array(all))
            return .synthetic(try JSONEncoder().encode(JSONValue.object(page)))
        }
        page.model.changes.expect(
            ChangeNotice(
                rows: [
                    ChangedRow(type: "position", id: position), ChangedRow(type: "lot", id: lot.id),
                ], agentName: "Robin"))
        home.session.reads?.refresh("/positions/\(position)/lots")
        await home.wait("the figures") {
            page.view.window?.layoutIfNeeded()
            return Spoken.texts(in: page.view).contains("Robin · was 60 shares")
        }
        // They stand under the three lines of the figures, not on the last of them.
        let words = try #require(Spoken.frame(of: "Robin · was 60 shares", in: page.view))
        let above = try #require(Spoken.frame(of: "Also held in", in: page.view))
        #expect(words.maxY < above.minY - 55, "\(words) under \(above)")
        // Nothing on the page moves for the words.
        #expect(page.view.fittingSize.height == height)
        #expect(page.lists.lots.glowing[lot.id] != nil && page.lists.lots.glowing.count == 1)
        let row = try #require(page.model.lotRows.first)
        #expect(page.lists.lots.spoken?(row).contains(", Robin") == true)
        let cell = page.lists.lots.columnsByID["acquired"]?.cell(row)
        #expect(cell?.secondary?.hasPrefix("Robin") == true)
        #expect(cell?.secondary?.contains("Renamed") == true)
    }

    @Test func everyFormFitsItsSheet() async throws {
        let page = await open(InvestmentsHarness.ira, "EXIN")
        let position = try #require(page.model.editable)
        for action in [PositionForm.Action.add, .setQuantity, .buy, .split] {
            let form = try #require(
                PositionForm(
                    action, account: InvestmentsHarness.ira, position: position,
                    session: home.session))
            form.cashInLieu = "1"
            let host = NSHostingController(
                rootView: PositionSheet(form: form) {}.environment(\.values, home.session.values))
            // The least it says it needs, which a sheet's window takes.
            let size = host.sizeThatFits(in: NSSize(width: 1, height: 2_000))
            #expect(size.width >= 260 && size.width < 600 && size.height < 560, "\(action) \(size)")
        }
    }

    @Test func aLotShowsBesideItsRow() async throws {
        let page = await open(InvestmentsHarness.plan, "EXTM")
        let lot = page.model.lot(try #require(page.model.lotRows.first?.lot))
        await home.wait("the lot") { lot.hasRead }
        let host = NSHostingController(
            rootView: LotPopover(
                lot: lot, openSale: { _ in }, void: { _ in }, change: { try await $0() }
            )
            .environment(\.values, home.session.values))
        let size = host.sizeThatFits(in: NSSize(width: 2_000, height: 2_000))
        #expect(size.width == 400 && size.height > 300 && size.height <= 480)
    }

    /// The first key goes into the first field, as at any sheet.
    @Test func aFormStartsInItsFirstField() async throws {
        let page = await open(InvestmentsHarness.ira, "EXIN")
        let window = try #require(page.view.window)
        PositionActions.show(
            .buy, account: InvestmentsHarness.ira, position: page.model.editable,
            session: home.session, in: window)
        let sheet = try #require(window.attachedSheet)
        let first = try #require(sheet.contentView?.firstTextField)
        #expect(sheet.initialFirstResponder === first)
        window.endSheet(sheet)
    }

    /// In the room that a window of the usual size leaves, no figure is cut and nothing scrolls.
    @Test func theLotsFitTheUsualWindow() async {
        for (account, symbol) in [
            (InvestmentsHarness.plan, "EXTM"), (InvestmentsHarness.stock, "EXCO"),
        ] {
            let page = await open(account, symbol)
            #expect(HoldingLists.fit(page.lists.lots, to: page.model.lotRows) <= 880, "\(symbol)")
            page.view.window?.layoutIfNeeded()
            #expect(home.cutFigures(in: page.lists.lots.table) == [], "\(symbol)")
        }
    }
}
