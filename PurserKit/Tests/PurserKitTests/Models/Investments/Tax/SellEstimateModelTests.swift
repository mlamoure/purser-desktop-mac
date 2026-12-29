import Foundation
import Testing

@testable import PurserKit

/// What If I Sell, over the synthetic household with a taxable account of every kind of lot.
@MainActor @Suite(.serialized) final class SellEstimateModelTests {
    private let session: AppSession

    init() async throws { session = await HoldingsModelTests.household(.investmentsTax) }

    private func open(
        _ account: String? = TaxModelTests.taxable, _ symbol: String? = "EXTM"
    ) async throws -> SellEstimateModel {
        let model = try #require(
            SellEstimateModel(scope: .all, account: account, symbol: symbol, session: session))
        model.start()
        await eventually("the account") { model.currency == "USD" }
        return model
    }

    private func values(_ model: SellEstimateModel) -> [String] { model.tiles.map(\.value) }

    @Test func theSharesStartAtWhatTheLotsHold() async throws {
        let model = try await open()
        await eventually("the estimate") { !model.tiles.isEmpty && !model.isStale }
        #expect(model.holding?.title == "EXTM · Taxable Brokerage")
        #expect(model.shares == "40" && model.way == .fifo && model.canEstimate)
        #expect(values(model) == ["$10,342.00", "+$40.00", "+$2,147.00"])
        #expect(model.tiles[0].detail == "at $258.55 a share")
        #expect(model.rows.count == 3 && model.rows[0].cells[.shares]?.text == "20 of 20")
        #expect(
            model.notes == [
                "20 of 60 EXTM shares are not in a lot. This estimate draws on lots only; a sale "
                    + "recorded in Purser names which shares it sells.",
                "Your broker's own lot method decides which shares a sale uses.",
            ])
        #expect(
            model.summary
                == "Proceeds $10,342.00, short-term gain +$40.00, long-term gain +$2,147.00")
        #expect(model.anchor?.label == "What if I sell 40 EXTM · First bought · Taxable Brokerage")
    }

    @Test func anotherMethodTakesOtherLots() async throws {
        let model = try await open()
        await eventually("the estimate") { !model.tiles.isEmpty }
        model.shares = "5"
        await eventually("five") { values(model).first == "$1,292.75" && !model.isStale }
        #expect(values(model)[2] == "+$536.75")
        model.way = .hifo
        await eventually("the highest cost") { values(model)[1] == "-$32.25" }
        #expect(model.reading("5") == "5" && model.reading("1,875") == "1875")
        #expect(model.reading("5x") == nil && model.reading("") == nil)
        // A number that is none asks nothing, and nothing is shown for it.
        model.shares = "5x"
        #expect(model.isWrong("5x") && model.tiles.isEmpty && model.anchor == nil)
    }

    @Test func sharesAreTakenFromChosenLots() async throws {
        let model = try await open()
        await eventually("the estimate") { !model.tiles.isEmpty }
        model.way = .choose
        await eventually("the lots") { model.lots.count == 4 }
        #expect(model.lots.last?.title == "Not in a lot" && model.lots.last?.left == "20")
        #expect(model.tiles.isEmpty)
        let newest = try #require(
            model.lots.first { $0.title.hasPrefix("Dec 6, 2026") } ?? model.lots.dropLast().last)
        model.shares = "12"
        model.take("10", from: newest.id)
        model.take("2", from: "unallocated")
        await eventually("the chosen") { values(model).first == "$3,102.60" }
        #expect(model.rows.last?.cells[.gain]?.text == "gain unknown")
        #expect(
            model.notes == ["Your broker's own lot method decides which shares a sale uses."])
        #expect(model.anchor?.anchor["lots"]?.elements.count == 2)
        #expect(model.anchor?.anchor["method"] == nil)
    }

    @Test func aRefusalIsToldAndCanBeAskedAbout() async throws {
        let model = try await open(TaxModelTests.taxable, "EXIN")
        await eventually("the estimate") { !model.tiles.isEmpty }
        #expect(model.notes.contains("1 lot has no cost: left out of the gains."))
        model.way = .hifo
        await eventually("the refusal") { !model.problems.isEmpty }
        #expect(model.problems[0].contains("no basis") && model.tiles.isEmpty)
        #expect(model.anchor != nil)
    }

    @Test func anotherHoldingStartsAnew() async throws {
        let model = try await open()
        await eventually("the estimate") { !model.tiles.isEmpty }
        model.way = .lifo
        let other = try #require(model.holdings.first { $0.symbol == "EXCO" })
        model.choose(other)
        #expect(model.tiles.isEmpty)
        await eventually("the other") { values(model).first == "$9,534.42" }
        #expect(model.shares == "147" && model.way == .fifo)
    }

    @Test func aHoldingThatCannotBeEstimatedSaysWhy() async throws {
        let model = try await open(TaxModelTests.taxable, "EXBD")
        await eventually("the holding") { model.holding?.symbol == "EXBD" }
        #expect(model.holding?.reason == "No lots" && !model.canEstimate && model.tiles.isEmpty)
        #expect(
            model.holdings.first { $0.symbol == "EXOL" }?.reason
                == "Its lots hold more than the account reports")
    }

    @Test func withoutAHoldingTheFirstThatCanBeSold() async throws {
        let model = try await open(nil, nil)
        await eventually("the estimate") { !model.tiles.isEmpty }
        #expect(model.holding?.title == "EXTM · Taxable Brokerage")
    }
}
