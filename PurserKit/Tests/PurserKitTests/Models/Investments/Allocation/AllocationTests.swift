import Foundation
import Testing

@testable import PurserKit

/// The asset mix over the synthetic household, without a view.
@MainActor @Suite(.serialized) final class AllocationModelTests {
    private let session: AppSession
    private let choices: InvestmentChoices

    init() async throws {
        choices = InvestmentChoices(preferences: MemoryDefaults())
        choices.period = .threeMonths
        session = await HoldingsModelTests.household()
    }

    private func open(account: String? = nil) async throws -> AllocationModel {
        let model = try #require(
            AllocationModel(account: account, choices: choices, session: session))
        model.start()
        await eventually("the mix") {
            model.hasRead && model.chart != nil && !model.isStale
                // Of the accounts, which are a read of their own.
                && model.accounts.currency == "USD"
        }
        return model
    }

    private func row(_ id: String, _ model: AllocationModel) throws -> AnalysisRow<MixColumn> {
        try #require(model.rows.first { $0.id == id })
    }

    @Test func classesOpenToWhatIsInThem() async throws {
        let model = try await open()
        let stocks = try row("us_stocks", model)
        #expect(stocks.cells[.share]?.text == "47.9%" && stocks.cells[.target]?.text == "—")
        #expect(stocks.children?.isEmpty == false && stocks.swatch == .assetClass(.usStocks))
        #expect(model.rows.last?.cells[.value]?.text == "$84,095.22")
        #expect(model.rows.last?.cells[.share]?.text == "100.0%")
        let cash = try row("cash", model)
        #expect(cash.all.contains { $0.cells[.name]?.detail == "in your accounts" })
        #expect(model.bar.first?.words == "US stocks 47.9%")
        #expect(model.targetBar.isEmpty && !model.hasTarget && model.targetWords == nil)
    }

    @Test func whatIsUnclassifiedIsNamed() async throws {
        let model = try await open()
        let found = try #require(model.unclassified)
        #expect(found.title.hasSuffix("(12.0%) is unclassified"))
        #expect(found.holdings.map(\.symbol) == ["EXCO", "EXOL"] && found.more == 0)
        #expect(
            model.unclassifiedAnchors.map(\.label)
                == ["EXCO (unclassified)", "EXOL (unclassified)"])
    }

    @Test func aTargetIsSetAndCleared() async throws {
        let model = try await open()
        let form = try #require(model.targetForm())
        #expect(form.title == "Target for All accounts" && !form.isStored && !form.addsUp)
        form.shares = [.usStocks: "55", .internationalStocks: "25", .bonds: "15", .cash: "4"]
        #expect(!form.addsUp && form.totalWords(session.values) == "99.0%, not 100%")
        form.shares[.cash] = "5"
        #expect(form.addsUp && form.totalWords(session.values) == "100.0%")
        try await form.save()
        await eventually("the target") { model.hasTarget }
        #expect(model.targetWords == "Target · set by you")
        #expect(model.targetNote == "Unclassified has no target")
        #expect(try row("us_stocks", model).cells[.drift]?.text.hasPrefix("-7.1 pts · ") == true)
        #expect(
            model.targetBar.map(\.assetClass) == [.usStocks, .internationalStocks, .bonds, .cash])
        let again = try #require(model.targetForm())
        #expect(again.isStored && again.shares[.usStocks] == "55")
        try await again.clear()
        await eventually("no target") { !model.hasTarget }
    }

    @Test func aHoldingIsClassified() async throws {
        let model = try await open()
        let holding = ClassifiedHolding(symbol: "EXOL", name: nil)
        let form = try #require(model.form(for: holding))
        #expect(form.title == "What does EXOL hold?" && form.choice == nil && !form.isStored)
        #expect(!form.isReady)
        form.choice = .all(.usStocks)
        try await form.save()
        await eventually("one left") { model.unclassified?.holdings.map(\.symbol) == ["EXCO"] }
        let again = try #require(model.form(for: holding))
        #expect(
            again.isStored && again.choice == .all(.usStocks) && again.shares == [.usStocks: "100"])
        again.choice = .blend
        again.shares = [.usStocks: "60", .bonds: "40"]
        try await again.save()
        await eventually("a blend") { model.form(for: holding)?.choice == .blend }
        #expect(
            try row("bonds", model).all.contains {
                $0.cells[.name]?.detail?.hasSuffix("40% of it") == true
            })
        try await again.clear()
        await eventually("both again") { model.unclassified?.holdings.count == 2 }
    }

    @Test func aPastDayHasNoTargetToSet() async throws {
        let model = try await open()
        #expect(model.canSetTarget)
        choices.asOf = LedgerDay("2020-01-01")
        await eventually("nothing held") { model.isEmpty && !model.isStale }
        #expect(!model.canSetTarget && model.rows.isEmpty && model.unclassified == nil)
    }

    @Test func eachClassSitsSomewhere() async throws {
        let model = try await open()
        #expect(model.showsLocation)
        for grouping in LocationGrouping.allCases {
            let columns = model.locationColumns(grouping)
            #expect(columns.first == .name && columns.last == .total && columns.count > 3)
            let rows = model.locationRows(grouping)
            #expect(rows.last?.isTotal == true)
            #expect(rows.last?.cells[.total]?.text == "$84,095.22")
        }
        #expect(try await !open(account: HoldingsModelTests.ira).showsLocation)
    }

    /// A class that sits somewhere and that the mix does not name is not worth $0.00.
    @Test func aClassTheMixLacksHasNoFigure() async throws {
        let backend = SyntheticBackend(rows: 60, scene: .investments)
        let whole = try #require(backend.handler(of: "/investments/allocation"))
        backend.answer("/investments/allocation") { request in
            let answer = try whole(request).decode(JSONValue.self)
            let classes = answer["classes"]?.elements.filter { $0["class"] != "us_stocks" } ?? []
            return try .synthetic(answer.with(["classes": .array(classes)]))
        }
        let session = AppSession(household: backend)
        session.start()
        await eventually("the session") { session.today != nil }
        let model = try #require(AllocationModel(choices: choices, session: session))
        model.start()
        await eventually("where each class sits") {
            !model.locationRows(.taxType).isEmpty && model.accounts.currency == "USD"
        }
        let stocks = try #require(model.locationRows(.taxType).first { $0.id == "us_stocks" })
        #expect(stocks.cells[.total] == HoldingCell.none())
        #expect(model.locationRows(.taxType).last?.cells[.total]?.text == "$84,095.22")
    }
}

/// Percentages as they are typed.
@MainActor struct MixFormTests {
    @Test func sharesAreAddedExactly() {
        #expect(MixForm.total(["33.3", "33.3", "33.4"]) == 100)
        #expect(MixForm.total(["100.0"]) == 100 && MixForm.total([".5", "99.5", ""]) == 100)
        #expect(MixForm.total(["99", "0.9"]) == Decimal(string: "99.9"))
        #expect(MixForm.total(["", " "]) == nil && MixForm.total(["1,5"]) == nil)
    }

    @Test func onlyNumbersAreShares() {
        for good in ["", "5", "5.", "5.25", ".5", " 5 "] { #expect(MixForm.plain(good) != nil) }
        for bad in ["-5", "5%", "1.2.3", "a", ".", "1e2"] { #expect(MixForm.plain(bad) == nil) }
        #expect(MixForm.typed("54.5000") == "54.5" && MixForm.typed("100") == "100")
        #expect(MixForm.typed("60.0") == "60")
        // Where a comma stands before the decimals, a point does not.
        #expect(MixForm.typed("54.5000", ",") == "54,5" && MixForm.plain("33,5", ",") == "33.5")
        #expect(MixForm.plain("33.5", ",") == nil && MixForm.total(["33,5", "66,5"], ",") == 100)
    }
}
