import Foundation
import Testing

@testable import PurserKit

/// The holdings over the synthetic household with every kind of account, without a view.
@MainActor @Suite(.serialized) final class HoldingsModelTests {
    private let session: AppSession
    private let choices: InvestmentChoices
    private let preferences: UserDefaults

    static let plan = "f5298bac-ca6f-57fd-9a0f-419bfaf720c4"
    static let ira = "a62d0317-d355-59f4-9e02-d487379206bd"

    init() async throws {
        preferences = MemoryDefaults()
        choices = InvestmentChoices(preferences: preferences)
        session = await Self.household()
    }

    static func household(_ scene: SyntheticScene? = .investments) async -> AppSession {
        let session = AppSession(household: SyntheticBackend(rows: 200, scene: scene))
        session.start()
        await eventually("the session") {
            session.today != nil && !session.accounts.isEmpty && session.person != nil
        }
        return session
    }

    private func open(account: String? = nil) async throws -> HoldingsModel {
        let model = try #require(
            HoldingsModel(account: account, choices: choices, session: session))
        model.start()
        await eventually("the holdings") {
            !model.rows.isEmpty && (account != nil || model.chart != nil)
        }
        #expect(model.chartProblem == nil)
        return model
    }

    private func names(_ rows: [HoldingsRow]?) -> [String] { (rows ?? []).map(\.name) }

    private func find(_ name: String, in rows: [HoldingsRow]) -> HoldingsRow? {
        for row in rows {
            if row.name == name { return row }
            if let found = find(name, in: row.children ?? []) { return found }
        }
        return nil
    }

    // MARK: Changes

    @Test func aHoldingThatChangedSaysWhatItWas() async throws {
        let backend = SyntheticBackend(rows: 200, scene: .investments)
        let isChanged = Mutexed(false)
        let portfolio = try #require(backend.handler(of: "/holdings/portfolio"))
        backend.answer("/holdings/portfolio") { request in
            let answer = try portfolio(request)
            guard isChanged.value else { return answer }
            let text = String(decoding: answer.body, as: UTF8.self)
                .replacing("15513.0000", with: "15600.0000")
            return .synthetic(Data(text.utf8))
        }
        let session = AppSession(household: backend)
        session.start()
        await eventually("the session") { session.today != nil && session.person != nil }
        let model = try #require(HoldingsModel(choices: choices, session: session))
        func fund() -> HoldingsRow? {
            find("Retirement Plan", in: model.rows)?.children?.first { $0.name == "EXTM" }
        }
        var lit: Set<String> = []
        model.onGlow = { if $1 { lit.formUnion($0) } }
        model.start()
        await eventually("the holdings") { !model.rows.isEmpty }
        model.compare()
        let position = try #require(fund()?.position)
        model.open(position)
        await eventually("the lots") {
            fund()?.children?.contains { $0.kind != .note } == true
        }
        // Lots that were just opened are not new.
        model.compare()
        #expect(lit.isEmpty)

        isChanged.value = true
        session.reads?.refresh("/holdings/portfolio")
        await eventually("the new value") {
            fund()?.cells[.value]?.text == "$15,600.00"
        }
        model.compare()
        let row = try #require(fund())
        #expect(lit == [row.id])
        #expect(model.change(on: row) == "was $15,513.00")
        // Another question has other lines, and none of them changed.
        lit = []
        choices.grouping = .holding
        await eventually("one line for each security") {
            !model.rows.isEmpty && find("Retirement Plan", in: model.rows)?.kind != .account
        }
        model.compare()
        #expect(lit.isEmpty && model.change(on: row) == nil)
    }

    // MARK: Groupings

    @Test func accountsStandUnderTheirGroupWithTheTotalAtTheFoot() async throws {
        let model = try await open()
        #expect(model.subtitle == "4 accounts")
        #expect(names(model.rows) == ["Brokerage", "Retirement", "Total"])
        #expect(model.rows.last?.cells[.value]?.text == "$84,095.22")
        let plan = try #require(find("Retirement Plan", in: model.rows))
        #expect(
            plan.detail
                == "401(k) or 403(b) · Tax-deferred · From SimpleFIN · as of Dec 26, 2026")
        #expect(names(plan.children) == ["EXAMPLE 2050 TRUST", "EXTM", "EXBD", "Cash"])
        #expect(plan.route == .account(Self.plan, transaction: nil))
        let fund = try #require(plan.children?[1])
        #expect(fund.words == "Example Total Market Fund · 3 lots")
        #expect(fund.cells[.shares]?.text == "60")
        #expect(fund.cells[.price]?.text == "$258.55")
        #expect(
            fund.cells[.totalGain]
                == HoldingCell(
                    "+$5,313.00", detail: "+52.09%", tone: .positive, exact: "5313.0000"))
        #expect(fund.route == .holding(account: Self.plan, symbol: "EXTM"))
        #expect(
            fund.spoken
                == "EXTM, Example Total Market Fund · 3 lots, value $15,513.00, "
                + "total gain +$5,313.00 +52.09%")
    }

    @Test(arguments: HoldingsGrouping.allCases)
    func everyGroupingAndColumnSetIsRead(_ grouping: HoldingsGrouping) async throws {
        let model = try await open()
        choices.grouping = grouping
        await eventually("\(grouping)") { !model.isStale && model.problem == nil }
        for set in HoldingColumnSet.allCases {
            model.columns = Set(set.columns)
            await eventually("\(grouping), \(set)") { !model.isStale }
            #expect(model.problem == nil && model.rows.last?.kind == .total)
        }
    }

    @Test func aHoldingOfSeveralAccountsOpensToThem() async throws {
        let model = try await open()
        choices.grouping = .holding
        await eventually("the holdings") { model.rows.contains { $0.name == "EXTM" } }
        let fund = try #require(model.rows.first { $0.name == "EXTM" })
        #expect(fund.children?.count == 2)
        #expect(fund.detail == "Example Total Market Fund · 2 accounts")
        #expect(fund.anchor?.label == "Holding · EXTM across 2 accounts")
        #expect(fund.anchor?.anchor["account_id"] == nil)
        #expect(model.rows.last?.cells[.totalGain]?.text == "+$15,437.19")
    }

    /// By asset class a line counts with the server's part of it, not with all.
    @Test func aPartOfAHoldingShowsTheServersPartOfItsFigures() async throws {
        let model = try await open()
        choices.grouping = .assetClass
        await eventually("the classes") { model.rows.first?.name == "US stocks" }
        let trust = model.rows.compactMap { section in
            section.children?.first { $0.name == "EXAMPLE 2050 TRUST" }
        }
        #expect(trust.count > 1)
        for row in trust {
            #expect(row.detail?.contains("of it") == true)
            #expect(row.children?.first?.cells[.value] == row.cells[.value])
        }
        #expect(find("Cash in your accounts", in: model.rows)?.cells[.value]?.text == "$871.10")
    }

    // MARK: Rows

    @Test func whatIsUnusualIsAWordInTheRow() async throws {
        let model = try await open(account: Self.ira)
        func words(_ symbol: String) -> [String] {
            find(symbol, in: model.rows)?.flags.map(\.words) ?? []
        }
        #expect(words("EXOL").contains("stale"))
        #expect(words("EXNP").contains("no price"))
        #expect(words("EXCN").contains("crypto"))
        #expect(words("EXIN").contains("$329.50 in transit"))
        // What needs attention is not what a narrow column cuts.
        #expect(find("EXOL", in: model.rows)?.words?.hasPrefix("stale") == true)
        #expect(find("EXNP", in: model.rows)?.cells[.value]?.text == Values.missing)
    }

    @Test func soldHoldingsAreAGroupAtTheEndOfTheirAccount() async throws {
        let model = try await open(account: Self.ira)
        await eventually("what was sold") { find("Sold holdings", in: model.rows) != nil }
        #expect(names(model.rows.suffix(2)) == ["Sold holdings", "Total"])
        let sold = try #require(model.rows.dropLast().last?.children?.first)
        #expect(sold.name == "EXSD" && sold.route == .holding(account: Self.ira, symbol: "EXSD"))
    }

    @Test func lotsAreReadWhenTheirHoldingOpens() async throws {
        let model = try await open(account: Self.plan)
        let fund = try #require(find("EXTM", in: model.rows))
        #expect(names(fund.children) == ["Loading lots…"])
        model.open(try #require(fund.position))
        await eventually("the lots") { find("EXTM", in: model.rows)?.children?.count == 4 }
        let lots = try #require(find("EXTM", in: model.rows)?.children)
        #expect(
            names(lots) == ["Jul 9, 2024", "Jul 9, 2025", "Dec 9, 2026", "Not in a lot"]
                || lots.last?.name == "Not in a lot")
        #expect(lots[0].cells[.price]?.text == "$151.20 cost")
        #expect(lots[0].cells[.weight]?.text == "Long")
        #expect(lots[3].cells[.totalGain]?.text == "basis unknown")
        // A lot's return is asked for only under a column that shows it.
        model.columns = Set(HoldingColumnSet.performance.columns)
        await eventually("the returns") {
            find("EXTM", in: model.rows)?.children?.first?.cells[.yourReturn]?.detail
                == "since bought"
                && find("EXTM", in: model.rows)?.children?.first?.cells[.yourReturn]?.text
                    != Values.missing
        }
    }

    @Test func searchFindsASymbolOrANameAndHidesTheRest() async throws {
        let model = try await open()
        model.search = "total market"
        #expect(names(model.rows) == ["Brokerage", "Retirement"])
        #expect(find("Cash", in: model.rows) == nil && find("EXBD", in: model.rows) == nil)
        #expect(find("EXTM", in: model.rows) != nil)
        model.search = "nothing like it"
        #expect(model.rows.isEmpty && model.emptyWords == "No holding matches.")
    }

    // MARK: Choices

    @Test func aPeriodIsAskedForOnlyWhenAColumnShowsIt() {
        func query(_ request: APIRequest) -> [String] {
            request.query.map { "\($0.name)=\($0.value ?? "")" }
        }
        #expect(
            query(
                .portfolio(
                    .account("a"), grouping: .holding, period: nil, benchmarks: ["VTI"],
                    asOf: nil)) == ["account=a"])
        #expect(
            query(
                .portfolio(
                    .group("retirement"), grouping: .taxType, period: .threeYears,
                    benchmarks: [], asOf: LedgerDay("2026-06-30"))) == [
                    "group=retirement", "group_by=tax_treatment", "period=3y", "benchmark=none",
                    "as_of=2026-06-30",
                ])
        #expect(
            query(
                .performance(
                    .account("a"), symbol: "EX A", period: .year, benchmarks: ["VTI", "BND", "X"])
            ) == [
                "account=a", "symbol=EX A", "period=1y", "benchmark=VTI", "benchmark=BND",
                "chart=true",
            ])
    }

    @Test func choicesAreRememberedButNotTheDay() {
        choices.group = "retirement"
        choices.grouping = .assetClass
        choices.period = .month
        choices.choose(LedgerDay("2026-09-27")!, today: session.today)
        let later = InvestmentChoices(preferences: preferences)
        #expect(later.group == "retirement" && later.grouping == .assetClass)
        #expect(later.period == .month && later.asOf == nil)
        choices.choose(session.today!, today: session.today)
        #expect(choices.asOf == nil)
    }

    @Test func aGroupWithoutAccountsReadsAsEveryAccount() async throws {
        let session = await Self.household(nil)
        choices.group = "retirement"
        let model = try #require(HoldingsModel(choices: choices, session: session))
        model.start()
        await eventually("every account") { model.scope == .all && !model.rows.isEmpty }
        #expect(choices.group == "retirement")
    }

    @Test func anEarlierDayIsReadAndSaid() async throws {
        let model = try await open()
        choices.choose(LedgerDay("2026-09-27")!, today: session.today)
        await eventually("the day") {
            model.chart?.tiles.first?.detail?.contains("to Sep 27, 2026") == true && !model.isStale
        }
        #expect(model.problem == nil && model.chartProblem == nil)
        #expect(model.day?.iso == "2026-09-27")
    }

    @Test func theValueChartSaysWhatWasGained() async throws {
        let model = try await open()
        let chart = try #require(model.chart)
        #expect(chart.tiles.first?.value == "$84,095.22")
        #expect(
            chart.tiles.first?.detail
                == "+$8,196.12 (11.6%) gained in the past year, after $9,210.68 you added")
        #expect(chart.series.map(\.name) == ["Starting value plus money added", "Value"])
        #expect(chart.bracket?.label == "+$8,196 gain")
        #expect(model.priceNotice == "1 holding with a stale price. 1 holding with no price.")
        #expect(model.tiles.map(\.label) == ["Securities", "Cash", "Total"])
    }

    @Test func builtInColumnSetsAreRecognisedWhateverTheirOrder() {
        for set in HoldingColumnSet.allCases {
            #expect(HoldingColumnSet.of(Set(set.columns.reversed())) == set)
        }
        #expect(HoldingColumnSet.of([.value, .lots]) == nil)
        #expect(HoldingColumnSet.simple.columns.allSatisfy { !$0.needsPeriod })
        #expect(HoldingColumnSet.performance.columns.contains { $0.needsPeriod })
    }
}
