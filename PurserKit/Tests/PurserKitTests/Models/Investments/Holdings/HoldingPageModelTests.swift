import Foundation
import Testing

@testable import PurserKit

/// A holding's page over the synthetic household, without a view.
@MainActor @Suite(.serialized) final class HoldingPageModelTests {
    private let session: AppSession
    private let choices: InvestmentChoices

    init() async throws {
        choices = InvestmentChoices(preferences: MemoryDefaults())
        session = await HoldingsModelTests.household()
    }

    private func open(_ symbol: String, in account: String) async throws -> HoldingPageModel {
        let model = try #require(
            HoldingPageModel(
                account: account, symbol: symbol, choices: choices, session: session))
        model.start()
        await eventually("the holding") { model.hasRead || model.emptyWords != nil }
        return model
    }

    private var plan: String { HoldingsModelTests.plan }
    private var ira: String { HoldingsModelTests.ira }
    private var stock: String { "9e82a772-54db-42bd-ad0d-02cd884ed40d" }

    // MARK: Figures and lots

    @Test func aFedHoldingShowsItsLotsAndWhatIsInNone() async throws {
        let model = try await open("extm", in: plan)
        await eventually("the lots") { model.lotRows.count == 5 && model.realizedGains != nil }
        #expect(model.symbol == "EXTM" && model.name == "Example Total Market Fund")
        #expect(
            model.subtitle
                == "Retirement Plan · from SimpleFIN · $258.55 as of Dec 26, 2026")
        #expect(model.tiles.map(\.label) == ["Shares", "Value", "Cost basis", "Unrealized gain"])
        #expect(model.tiles[0].value == "60" && model.tiles[3].tone == .positive)
        #expect(model.lotRows[3].cells[.acquired]?.text == "Not in a lot")
        #expect(model.lotRows[4].isTotal && model.lotRows[4].cells[.shares]?.text == "60")
        #expect(model.lotRows[0].lot != nil)
        #expect(
            model.lotsSubtitle?.hasPrefix("3 open lots, oldest first · broker's lot list") == true)
        #expect(model.realizedGains?.title == "Realized in 2026")
        #expect(model.realizedGains?.tiles.map(\.value) == ["+$1,531.60", "-$40.00"])
        #expect(model.realizedGains?.note == "From 2 sales")
        await eventually("the others") { !model.alsoHeldIn.isEmpty }
        #expect(model.alsoHeldIn.map(\.name) == ["Index Brokerage"])
        #expect(!model.canEdit)
        #expect(model.anchor?.label == "Holding · EXTM in Retirement Plan")
    }

    /// The Linux app's test of a sold-out holding: its closed lots are still there.
    @Test func aSoldHoldingIsFoundByItsClosedPosition() async throws {
        let model = try await open("EXSD", in: ira)
        #expect(model.emptyWords == nil && model.tiles[0].value == "0")
        #expect(model.anchor == nil)
        #expect(model.editable?.canClose == true)
        #expect(model.editable?.allows(.split) == false)
    }

    @Test func aHoldingWithoutAPositionShowsTheFeedsLine() async throws {
        let model = try await open("EXBD", in: plan)
        #expect(!model.hasLots && model.showsPerformance && model.lotsSubtitle == nil)
        #expect(model.tiles[0].value == "210.5")
        #expect(model.subtitle?.contains("from SimpleFIN") == true)
    }

    @Test func aSymbolThatIsNotHeldIsSaid() async throws {
        let model = try await open("EXTM", in: ira)
        await eventually("words") { model.emptyWords != nil }
        #expect(!model.hasRead)
    }

    @Test func closedLotsAreListedAndVoided() async throws {
        let model = try await open("EXTM", in: plan)
        await eventually("the lots") { !model.lotRows.isEmpty }
        #expect(model.closedLotRows.isEmpty)
        model.showsClosedLots = true
        await eventually("the closed lots") { model.closedLotRows.count == 3 }
        #expect(model.closedLotRows.contains { $0.cells[.proceeds]?.text == "no sale" })
        let washed = try #require(
            model.closedLotRows.first { $0.cells[.washSale]?.text != Values.missing })
        #expect(washed.canVoid)
        try await model.voidClosedLot(washed.id)
        await eventually("the void") {
            model.closedLotRows.first { $0.id == washed.id }?.cells[.state]?.text == "Voided"
        }
        let voided = try #require(model.closedLotRows.first { $0.id == washed.id })
        #expect(voided.isQuiet && !voided.canVoid)
        await eventually("the gains") { model.realizedGains?.note.hasPrefix("From 1 sale") == true }
    }

    @Test func aLotTellsHowItOpenedAndTakesAName() async throws {
        let model = try await open("EXTM", in: plan)
        await eventually("the lots") { !model.lotRows.isEmpty }
        let id = try #require(model.lotRows.first?.lot)
        let lot = model.lot(id)
        #expect(lot.title == "Lot details")
        await eventually("the lot") { lot.hasRead }
        #expect(lot.title.hasPrefix("Lot acquired "))
        #expect(
            lot.tiles.map(\.label) == [
                "Shares left", "Cost basis left", "Value", "Unrealized gain",
            ])
        #expect(lot.facts.contains { $0.label == "Cost basis" })
        #expect(lot.history.first?.id == "opened" && lot.canRename)
        try await lot.rename(to: " Payroll plan ")
        await eventually("the name") {
            model.lotRows.first?.cells[.acquired]?.detail?.contains("Payroll plan") == true
        }
    }

    // MARK: What changed a moment ago

    @Test func figuresAndLotsThatChangedSayWhatTheyWere() async throws {
        let backend = SyntheticBackend(rows: 200, scene: .investments)
        let isChanged = Mutexed(false)
        let lots = try #require(backend.handler(of: "/positions/{id}/lots"))
        backend.answer("/positions/{id}/lots") { request in
            let answer = try lots(request)
            guard isChanged.value else { return answer }
            var read = try JSONDecoder().decode(JSONValue.self, from: answer.body)
            guard case .object(var page) = read, case .object(var held)? = page["position"],
                case .array(var all)? = page["lots"], case .object(var lot)? = all.first
            else { return answer }
            held["quantity"] = "61.0000"
            lot["plan"] = "Renamed"
            all[0] = .object(lot)
            (page["position"], page["lots"]) = (.object(held), .array(all))
            read = .object(page)
            return .synthetic(try JSONEncoder().encode(read))
        }
        let session = AppSession(household: backend)
        session.start()
        await eventually("the session") { session.today != nil && session.person != nil }
        let model = try #require(
            HoldingPageModel(account: plan, symbol: "EXTM", choices: choices, session: session))
        var lit: Set<String> = []
        model.onGlow = { if $1 { lit.formUnion($0) } }
        model.start()
        await eventually("the lots") { model.lotRows.count == 5 && model.changes.shown != nil }
        // The first answer is no change.
        #expect(lit.isEmpty && model.figuresChange == nil)
        let (first, second) = (model.lotRows[0].id, model.lotRows[1].id)
        let position = try #require(model.position?.id)

        isChanged.value = true
        model.changes.expect(
            ChangeNotice(
                rows: [
                    ChangedRow(type: "position", id: position), ChangedRow(type: "lot", id: first),
                ], agentName: "Robin"))
        session.reads?.refresh("/positions/\(position)/lots")
        await eventually("the change") { model.figuresChange == "Robin · was 60 shares" }
        #expect(lit == [first] && model.change(onLot: second) == nil)
        #expect(model.change(onLot: first)?.hasPrefix("Robin") == true)
        await eventually("it is over") {
            model.figuresChange == nil && model.change(onLot: first) == nil
        }
    }

    @Test func aWriteOfVeryManyRowsMarksNothing() async throws {
        let model = try await open("EXTM", in: plan)
        await eventually("the lots") { model.changes.shown != nil }
        let id = try #require(model.lotRows.first?.lot)
        model.changes.expect(ChangeNotice(rows: [], agentName: "Robin", isBulk: true))
        let lot = model.lot(id)
        await eventually("the lot") { lot.hasRead }
        try await lot.rename(to: "Payroll plan")
        await eventually("the name") {
            model.lotRows.first?.cells[.acquired]?.detail?.contains("Payroll plan") == true
        }
        #expect(model.change(onLot: id) == nil && model.figuresChange == nil)
    }

    // MARK: How it did

    @Test func theChartDrawsThePriceTheGrowthOrTheValue() async throws {
        let model = try await open("EXTM", in: plan)
        await eventually("the chart") { model.chart != nil }
        let growth = try #require(model.chart)
        #expect(growth.legend.first?.label.hasPrefix("EXTM") == true)
        #expect(growth.axisLabels([Money("0.05")!], values: session.values) == ["+5%"])
        model.mode = .price
        #expect(model.chart?.legend.first?.label == "EXTM price")
        #expect(model.chart?.emptyReason == nil)
        model.mode = .value
        let value = try #require(model.chart)
        #expect(value.legend.first?.label == "Value of your EXTM")
        #expect(value.marks.allSatisfy { $0.kind == .event } && !value.marks.isEmpty)
        #expect(value.legend.last?.swatch == .ring)
        #expect(value.steps.contains { !$0.card.notes.isEmpty })
        #expect(model.performanceTiles.count == 4)
        #expect(model.performanceTiles[0].label == "EXTM, past year")
        #expect(model.performanceTiles[2].label == "Your gain on it")
        #expect(model.chartAnchor?.label == "Chart · EXTM · My value")
    }

    @Test func atMostTwoAreComparedWith() async throws {
        let model = try await open("EXTM", in: plan)
        model.benchmarks = []
        model.toggleBenchmark("VTI")
        model.toggleBenchmark("BND")
        #expect(model.benchmarks == ["VTI", "BND"])
        model.toggleBenchmark("SPY")
        #expect(model.benchmarks == ["VTI", "SPY"])
        model.toggleBenchmark("VTI")
        #expect(model.benchmarks == ["SPY"])
    }

    // MARK: Vesting

    @Test func awardsShowTheirScheduleAndTakeAName() async throws {
        let model = try await open("EXCO", in: stock)
        await eventually("the awards") { model.vesting != nil }
        let vesting = try #require(model.vesting)
        #expect(vesting.subtitle.hasSuffix("unvested units are not in net worth"))
        #expect(vesting.tiles.map(\.label) == ["Unvested", "Next vest", "Vested so far"])
        #expect(vesting.awards.last?.isFullyVested == true || vesting.awards.count == 1)
        let award = try #require(vesting.awards.first)
        #expect(award.rows.last?.isTotal == true)
        #expect(award.rows.contains { $0.cells[.status]?.text.hasPrefix("Next · in ") == true })
        try await model.rename(award: award.id, to: "Welcome grant")
        await eventually("the name") {
            model.vesting?.awards.contains { $0.title == "Welcome grant" } == true
        }
    }
}
