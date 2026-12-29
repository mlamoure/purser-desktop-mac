import Foundation
import Synchronization
import Testing

@testable import PurserKit

/// An import over the recorded answers, without a window.
@MainActor @Suite(.serialized) struct ImportFlowTests {
    private let bench: ImportBench
    private var flow: ImportFlow { bench.flow }

    init() async throws { bench = try await ImportBench() }

    // MARK: From a file to its result

    @Test func aBanksExportGoesWhereThePersonSays() async throws {
        try await bench.open("Example Bank export.csv")
        #expect(flow.step == .accounts)
        #expect(flow.steps == [.file, .accounts, .review])
        #expect(flow.fileDetail == "CSV · 122 B")
        #expect(!flow.canContinue)
        #expect(flow.waitsFor == "Choose where the account under Needs you goes to go on.")
        let row = try #require(flow.accountGroups.first?.rows.first)
        #expect(flow.accountGroups.map(\.group) == [.needsYou])
        #expect(row.chosen == .undecided)
        #expect(row.creates.map(\.title) == ["Create New Account with a Name…"])

        flow.choose(.account(path: "assets.savings"), for: row.account)
        #expect(!flow.canContinue)
        await bench.counted()
        #expect(flow.canContinue)
        #expect(flow.accountGroups.first?.rows.first?.outcome == "Chosen")
        flow.goOn()
        #expect(flow.step == .review)
        let review = try #require(flow.review)
        #expect(
            review.title == "3 new transactions from Dec 1, 2026 to Dec 4, 2026 into 1 account")
        #expect(review.button == "Import 3 Transactions")
        #expect(review.lines.map(\.text) == ["Into accounts you have: Savings."])
        #expect(review.accounts.map(\.numbers) == [["3", "0", "0", "0"]])

        flow.importNow()
        let report = try await bench.report()
        #expect(report.title == "Imported 3 new transactions")
        #expect(
            report.next.map(\.title) == ["Categorize 3 transactions that came without a category"])
        #expect(!flow.isUnfinished)
        try bench.expectOneImportOfWhatWasCounted()
    }

    @Test func aNewAccountHasTheNameThePersonTypes() async throws {
        try await bench.open("Example Bank export.csv")
        let account = try #require(flow.base?.accounts.first)
        flow.choose(.createNamed, for: account)
        #expect(flow.accountGroups.first?.rows.first?.chosen == .createNamed)
        #expect(!flow.canContinue)
        for name in ["E", "Example", "Example Bank "] {
            flow.nameNew(account, name, type: "checking")
        }
        await bench.counted()
        #expect(bench.sent("preview").count == 3)
        #expect(
            flow.request.target(of: "__default__")
                == .create(name: "Example Bank", type: "checking", path: nil))
        #expect(flow.accountGroups.first?.rows.first?.outcome == "New at assets.example_bank")
        #expect(flow.canContinue)
    }

    @Test func anotherDateOrderReadsTheFileAgainAndKeepsTheChoice() async throws {
        try await bench.open("Example Bank export.csv")
        flow.choose(.account(path: "assets.savings"), for: try #require(flow.base?.accounts.first))
        await bench.counted()
        flow.readDates(as: "dmy")
        await bench.settled()
        #expect(flow.step == .review)
        #expect(flow.review?.title.contains("from Jan 12, 2026 to Apr 12, 2026") == true)
        #expect(flow.request.target(of: "__default__") == .account("assets.savings"))
    }

    @Test func columnsNobodyKnowsAreAskedFor() async throws {
        try await bench.open("Card export.csv")
        #expect(flow.step == .file)
        #expect(flow.unknownColumns == ["When", "Where", "How Much", "Remark"])
        #expect(flow.problem == nil)
        flow.use(columns: ["date": "When", "payee": "Where", "amount": "How Much"])
        await bench.settled()
        #expect(flow.step == .accounts)
        flow.choose(
            .account(path: "liabilities.card"), for: try #require(flow.base?.accounts.first))
        await bench.counted()
        flow.goOn()
        flow.importNow()
        #expect(try await bench.report().title == "Imported 2 new transactions")
        try bench.expectOneImportOfWhatWasCounted()
    }

    @Test func aRegisterStopsWhereACategoryHasNoPlace() async throws {
        try await bench.open("Household.qif")
        #expect(flow.step == .categories)
        #expect(flow.steps == [.file, .accounts, .categories, .review])
        #expect(flow.categoryGroups.map(\.group) == [.unplaced, .created, .matched])
        #expect(flow.left(in: .categories) == 1)
        flow.go(to: .review)
        #expect(flow.holds.map(\.sentence) == ["1 category cannot be placed as named."])
        #expect(!flow.canImport)
        flow.go(to: .categories)
        let odd = try #require(flow.categoryGroups.first?.rows.first)
        #expect(odd.value == nil)
        flow.place(odd.category, ":none")
        await bench.counted()
        flow.goOn()
        let review = try #require(flow.review)
        let uncleared = try #require(review.uncleared)
        #expect(uncleared.sentence == "2 rows the file never marked cleared.")
        #expect(uncleared.checkbox == "Post the 1 dated before")
        #expect(
            uncleared.newer == "The newer one lands as expected until your bank posts it.")
        #expect(flow.request.uncleared?.before?.iso == "2026-09-28")

        // The card's signs look reversed, and are flipped already.
        let card = try #require(
            flow.accountGroups.flatMap(\.rows).first { $0.id == "Store Card" })
        #expect(card.flip?.isOn == true)
        #expect(card.outcome == "New at liabilities.store_card")
        flow.importNow()
        let report = try await bench.report()
        #expect(report.summary == "2 accounts and 1 category were created.")
        #expect(report.next.last?.detail == "2 new accounts have none yet")
        try bench.expectOneImportOfWhatWasCounted()
    }

    @Test func aQuickenFileIsCountedAgainOnlyForReview() async throws {
        try await bench.open("Household.quicken")
        #expect(flow.problem == nil)
        #expect(flow.step == .accounts)
        #expect(flow.steps == ImportStep.allCases)
        #expect(flow.notes.map(\.code) == ["unknown_account_types"])
        let needs = try #require(flow.accountGroups.first)
        #expect(needs.group == .needsYou)
        #expect(needs.rows.map(\.id) == ["Joint Checking", "Old Savings", "Boat"])
        #expect(
            needs.rows[0].cutoffs.map(\.title) == [
                "Until Dec 23, 2026 (suggested; nothing left out)",
                "Until Dec 20, 2026 (nothing left out)",
            ])
        #expect(
            needs.rows[0].cutoffWords
                == "Your bank feed starts Dec 23, 2026. With that cutoff, the file and Purser "
                + "differ that day: $301.00 in the file and $251.50 in Purser.")

        let asked = bench.sent("preview").count
        flow.choose(.leaveOut, for: needs.rows[1].account)
        #expect(needs.rows[2].creates.count == ImportWords.accountTypes.count + 1)
        flow.choose(.create(type: "property"), for: needs.rows[2].account)
        #expect(flow.canContinue)
        flow.goOn()
        #expect(flow.step == .categories)
        flow.place(try #require(flow.categoryGroups.first?.rows.first).category, ":none")
        flow.goOn()
        #expect(flow.step == .investments)
        #expect(flow.securities == ["EXAMPLE PLAN FUND"])
        #expect(!flow.canContinue)
        flow.change { $0.setSymbol("EXPLAN", of: "EXAMPLE PLAN FUND") }
        flow.change { $0.setEntersPrices(true, of: "EXAMPLE PLAN FUND") }
        #expect(bench.sent("preview").count == asked)
        flow.goOn()
        #expect(flow.isCounting && flow.step == .investments)
        await bench.settled()
        #expect(flow.step == .review)
        #expect(bench.sent("preview").count == asked + 1)

        #expect(flow.review?.figures.map(\.value) == ["58", "8", "1", "2"])
        for _ in 0..<2 {
            let notice = try #require(flow.review?.notices.first)
            #expect(notice.title.hasPrefix("Read this first: "))
            flow.follow(notice)
            #expect(flow.isStale && !flow.canImport)
            flow.importNow()
            #expect(bench.sent("import").isEmpty)
            flow.countAgain()
            await bench.settled()
            #expect(!flow.isStale)
        }
        #expect(flow.canImport)
        flow.importNow()
        let report = try await bench.report()
        #expect(report.title == "Imported 57 new transactions")
        #expect(
            report.checked
                == "5 accounts match Quicken's balance at every year end. 1 differs, and 1 stays "
                + "open.")
        #expect(
            report.checks.map(\.reason) == [nil, "Left open: it holds $18.40"])
        #expect(report.next.map(\.place) == [.attention, .connections, .investments])
        try bench.expectOneImportOfWhatWasCounted()
    }

    @Test func aMemberLeavesHoldingsOut() async throws {
        let bench = try await ImportBench(scene: .member)
        let flow = bench.flow
        try await bench.open("Member.quicken")
        #expect(flow.step == .investments)
        let row = try #require(flow.investmentRows.first)
        #expect(row.chosen == .leaveOut)
        flow.choose(.create(type: "brokerage"), for: row.account)
        #expect(!flow.canContinue)
        #expect(flow.waitsFor?.hasPrefix("Only an admin can create an account") == true)
        flow.choose(.leaveOut, for: row.account)
        flow.goOn()
        #expect(flow.step == .review)
        let sentence =
            "Investment accounts left out: Brokerage Two. Only an admin can import holdings: ask "
            + "an admin to import them."
        #expect(flow.review?.lines.map(\.text).contains(sentence) == true)
        flow.importNow()
        #expect(try await bench.report().summary.hasSuffix(sentence))
    }

    @Test func theSameFileTwiceHasNothingNew() async throws {
        try await bench.bankFile()
        flow.importNow()
        _ = try await bench.report()
        flow.reset()
        #expect(flow.source == nil)
        try await bench.bankFile()
        #expect(flow.isNothingNew && !flow.canImport && !flow.isUnfinished)
        #expect(
            flow.nothingNewWords
                == "All 3 transactions are already in Purser. Importing it again would add nothing."
        )
        flow.importNow()
        #expect(bench.sent("import").count == 1)
    }

    @Test func anotherDatabaseIsRefused() async throws {
        try await bench.open("Notes.quicken")
        #expect(flow.problem?.title == "This is not a Quicken for Mac data file")
        #expect(flow.step == .file && !flow.canGoBack && !flow.isUnfinished)
    }
}
