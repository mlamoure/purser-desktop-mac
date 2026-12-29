import Foundation
import Testing

@testable import PurserKit

/// The tax view over the synthetic household with a taxable account of every kind of lot.
@MainActor @Suite(.serialized) final class TaxModelTests {
    private let session: AppSession
    private let choices = InvestmentChoices(preferences: MemoryDefaults())
    static let taxable = "285376b8-fb4e-53ed-8bb5-9dab6baf6652"
    static let index = "19e8165c-eaee-43a2-b269-8cd340abe90a"

    init() async throws { session = await HoldingsModelTests.household(.investmentsTax) }

    private func open(account: String? = nil) async throws -> TaxModel {
        let model = try #require(TaxModel(account: account, choices: choices, session: session))
        model.start()
        await eventually("the tax view") {
            !model.unsoldRows.isEmpty && !model.soldRows.isEmpty && !model.isStale
                && model.currency == "USD"
        }
        #expect(model.problem == nil && model.soldProblem == nil && model.unsoldProblem == nil)
        return model
    }

    private func names(_ rows: [TaxModel.Row]?) -> [String] {
        (rows ?? []).compactMap { $0.cells[.holding]?.text }
    }

    // MARK: The year

    @Test func theYearsFiguresAndWhatIsLeftOut() async throws {
        let model = try await open()
        #expect(model.years == [2026, 2025] && model.year == 2026)
        #expect(
            model.figures.map(\.tile.value) == ["+$1,491.60", "+$3,978.44", "$12.50", "-$125.10"])
        #expect(
            model.figures[0].tile.detail
                == "short-term -$40.00 · long-term +$1,531.60 · 1 lot with no term")
        #expect(model.figures[3].tile.detail == "2 lots are worth less than cost")
        #expect(
            model.leftOut == "Left out: Retirement Plan (tax-deferred) · Roth IRA (tax-free)")
        #expect(model.anchor?.label == "Tax view for 2026")
        #expect(
            model.anchor(of: model.figures[0]).label == "Sold in 2026 · +$1,491.60")
    }

    @Test func anotherYearKeepsWhatIsNotSold() async throws {
        let model = try await open()
        let unsold = model.unsoldRows
        model.chosenYear = 2025
        await eventually("2025") { model.soldTitle == "Sold in 2025" && !model.soldIsStale }
        await eventually("its sales") { model.soldRows.count == 2 }
        #expect(!model.hasWashSale && model.soldRows.last?.cells[.sold]?.text == "Long-term")
        #expect(model.unsoldRows.map(\.id) == unsold.map(\.id))
        #expect(model.exportName == "purser-sales-2025.csv")
    }

    @Test func lotsTurningLongTermSayWhen() async throws {
        let model = try await open()
        #expect(names(model.turningLong) == ["EXTM", "EXCO"] && model.showAllTurning == nil)
        let lot = try #require(model.turningLong.first)
        #expect(lot.cells[.longFrom]?.text == "Mar 2, 2027")
        #expect(lot.cells[.longFrom]?.detail == "in 66 days")
        #expect(lot.anchor?.label == "EXTM lot of Mar 1, 2026 · +$104.50")
        #expect(lot.anchor?.anchor["kind"] == "lot")
        #expect(lot.route == .holding(account: Self.taxable, symbol: "EXTM"))
    }

    // MARK: Not sold yet

    @Test func holdingsOpenToTheirLots() async throws {
        let model = try await open()
        let rows = model.unsoldRows
        #expect(names(rows).last == "Total" && rows.last?.isTotal == true && rows.count == 8)
        let fund = try #require(rows.first)
        #expect(
            fund.cells[.holding]?.detail == "Example Total Market Fund · 20 shares not in a lot")
        #expect(fund.cells[.lots]?.text == "3 lots" && fund.canEstimate && !fund.needsLots)
        #expect(names(fund.children) == ["Loading lots…"])
        model.open(try #require(fund.position))
        await eventually("the lots") { model.unsoldRows.first?.children?.count == 4 }
        let lots = try #require(model.unsoldRows.first?.children)
        #expect(names(lots).last == "Not in a lot")
        #expect(lots.last?.cells[.costBasis]?.text == "unknown")
        #expect(lots.contains { $0.cells[.lots]?.text == "long-term from Mar 2, 2027" })
        #expect(lots.contains { $0.cells[.lots]?.text == "Long" })
        #expect(
            fund.anchor?.label
                == "EXTM in Taxable Brokerage · $10,342.00 · Not sold yet")
    }

    @Test func aHoldingWithoutLotsShowsItsValueAndNoCost() async throws {
        let model = try await open()
        let without = model.unsoldRows.filter(\.needsLots)
        #expect(names(without) == ["EXTM", "EXIN", "EXBD"])
        #expect(without.allSatisfy { $0.children == nil && !$0.canEstimate })
        #expect(without[0].cells[.costBasis]?.text == Values.missing)
        #expect(without[0].cells[.value]?.text == "$10,342.00")
        let over = try #require(model.unsoldRows.first { $0.symbol == "EXOL" })
        #expect(over.cells[.lots]?.text == "not counted" && !over.needsLots && !over.canEstimate)
        #expect(
            model.excluded
                == "Not in the totals: 20 EXTM shares not in a lot (Taxable Brokerage) · EXOL: "
                + "lots hold more than Taxable Brokerage reports · 1 lot with no cost")
    }

    @Test(arguments: [(UnsoldView.lot, 14), (.losses, 3)])
    func theOtherViewsListLots(_ view: UnsoldView, _ count: Int) async throws {
        let model = try await open()
        model.view = view
        await eventually("the lots") { model.unsoldShown == view && !model.unsoldIsStale }
        #expect(model.unsoldRows.count == count && model.unsoldRows.last?.isTotal == true)
        #expect(model.unsoldRows.allSatisfy { $0.children == nil })
        #expect(model.unsoldRows.last?.anchor?.anchor["view"] == .string(view.rawValue))
        let first = model.unsoldRows[0]
        #expect(first.cells[.holding]?.detail?.hasSuffix(" sh") == true)
        // Two lots of one symbol differ in a file too, which has no second line.
        #expect(first.cells[.bought]?.exact.flatMap { LedgerDay($0) } != nil)
        #expect(Money(first.cells[.shares]?.exact)?.isPositive == true)
    }

    // MARK: Sold

    @Test func everySaleAndItsTotalsByTerm() async throws {
        let model = try await open()
        let rows = model.soldRows
        #expect(names(rows) == ["EXTM", "EXTM", "EXIN"] && model.hasWashSale)
        #expect(
            rows.suffix(3).map { $0.cells[.sold]?.text } == ["Short-term", "Long-term", "No term"])
        #expect(rows.filter(\.isTotal).count == 3)
        #expect(rows[2].cells[.costBasis]?.detail == "average cost")
        #expect(rows[2].cells[.term]?.text == Values.missing)
        // Both are of one day, in the server's order.
        #expect(
            Set(rows.prefix(2).map { $0.cells[.washSale]?.text }) == ["$40.00", Values.missing])
        #expect(rows[2].anchor?.anchor["event_id"] != nil)
        #expect(rows[0].anchor?.anchor["disposition_id"] != nil)
        #expect(
            model.lotSources.map(\.words)
                == ["lots imported from the broker as of Dec 25, 2026"])
    }

    @Test func theFileIsTheServersOwn() async throws {
        let model = try await open()
        #expect(model.canExport && model.exportName == "purser-sales-2026.csv")
        let file = String(decoding: try await model.export(), as: UTF8.self)
        #expect(file.contains("EXTM") && !model.isExporting)
    }

    // MARK: Scope

    @Test func oneAccountHasItsOwnFigures() async throws {
        let model = try await open(account: Self.taxable)
        #expect(model.unsoldRows.dropLast().allSatisfy { $0.account == Self.taxable })
        #expect(model.anchor?.anchor["account_id"] == .string(Self.taxable))
        #expect(!model.isEmpty && model.groups.isEmpty)
    }

    @Test func aGroupWithoutATaxedAccountSaysSo() async throws {
        choices.group = "retirement"
        let model = try #require(TaxModel(choices: choices, session: session))
        model.start()
        await eventually("the group") { model.hasNoTaxable }
        #expect(model.leftOut?.contains("Roth IRA (tax-free)") == true)
        #expect(!model.canExport && model.years.isEmpty && model.soldRows.isEmpty)
    }

    /// An import elsewhere is seen here.
    @Test func whatAnImportChangesIsReadAgain() async throws {
        let model = try await open()
        let importer = try #require(LotImportModel(account: Self.taxable, session: session))
        importer.read(try #require(SyntheticInvestmentsTax.files["lots"]), named: "lots.csv")
        await eventually("the preview") { importer.canImport }
        importer.importNow()
        await eventually("the new lots") {
            model.unsoldRows.first { $0.symbol == "EXBD" }?.cells[.lots]?.text == "2 lots"
        }
    }

    // MARK: Pages

    @Test func everyPageOfAListIsRead() async throws {
        let reads = try #require(session.reads)
        struct Page: Decodable, Sendable { let year: Int }
        // The two years stand for two pages: the first says that the second follows.
        let list = PagedRead<Int, TaxSummary> { $0.year == 2026 ? "2025" : nil }
        func read() {
            list.read(about: 1, from: reads) { cursor in
                .get("/investments/tax", query: [("year", cursor ?? "2026")])
            }
        }
        read()
        await eventually("the first") { list.answer?.pages.count == 1 }
        #expect(!list.isComplete)
        read()
        await eventually("the second") { list.answer?.pages.map(\.year) == [2026, 2025] }
        #expect(list.isComplete && !list.isStale)
    }
}
