import Foundation
import Testing

@testable import PurserKit

/// A target the person picks brings what the server suggests for it: where a bank feed takes over,
/// and whether the amounts are reversed. An ordinary bank export names no account, so for it the
/// server can say neither before the person has picked one.
@MainActor @Suite(.serialized) struct ImportTargetTests {
    private let bench: ImportBench
    private var flow: ImportFlow { bench.flow }

    private static let feed = "assets.joint_checking"
    private static let card = "liabilities.card"

    init() async throws {
        bench = try await ImportBench()
        bench.suggestOptions(
            ImportOptionsRule(feeds: [Self.feed: "2026-12-03"], reversed: [Self.card]))
        try await bench.open("Example Bank export.csv")
    }

    private var row: ImportAccountRow {
        get throws { try #require(flow.accountRows.first) }
    }

    private func send(to path: String) async throws {
        flow.choose(.account(path: path), for: try row.account)
        await bench.counted()
    }

    /// The options the import was sent with.
    private func imported() throws -> JSONValue? {
        guard case .data(let body, _) = try #require(bench.sent("import").last).body else {
            return nil
        }
        return try Coding.decoder.decode(JSONValue.self, from: body)["account_options"]?[
            ImportAccount.unnamed]
    }

    @Test func aFeedsMonthsAreLeftToTheFeed() async throws {
        try await send(to: Self.feed)
        #expect(try row.cutoff?.iso == "2026-12-03")
        #expect(try row.hasFreeCutoff)
        #expect(!flow.isStale)
        flow.goOn()
        #expect(flow.review?.button == "Import 1 Transaction")
        #expect(
            flow.review?.lines.map(\.text).contains(
                "Rows on or after an account's cutoff are not imported (2 rows).") == true)
        flow.importNow()
        _ = try await bench.report()
        #expect(try imported()?["cutoff"] == "2026-12-03")
        try bench.expectOneImportOfWhatWasCounted()
    }

    @Test func reversedAmountsAreFlippedAndSaidSo() async throws {
        #expect(try row.flip == nil)
        try await send(to: Self.card)
        #expect(
            try row.flip
                == .init(
                    title: "Amounts look reversed for a credit card: flip their signs", isOn: true)
        )
        flow.goOn()
        #expect(
            flow.review?.lines.map(\.text).contains(
                "The amounts of the file's rows are imported with their signs flipped.") == true)
        flow.importNow()
        _ = try await bench.report()
        #expect(try imported()?["invert"] == true)
        try bench.expectOneImportOfWhatWasCounted()
    }

    @Test func anotherTargetHasNothingOfTheOneBefore() async throws {
        try await send(to: Self.feed)
        try await send(to: "assets.savings")
        #expect(try row.cutoff == nil)
        #expect(try row.flip == nil)
        flow.goOn()
        flow.importNow()
        _ = try await bench.report()
        #expect(try imported() == nil)
        try bench.expectOneImportOfWhatWasCounted()
    }

    /// From one with a feed to one with reversed signs, before the first was even counted.
    @Test func theSuggestionIsThatOfTheLastTarget() async throws {
        flow.choose(.account(path: Self.feed), for: try row.account)
        flow.choose(.account(path: Self.card), for: try row.account)
        await bench.counted()
        #expect(try row.cutoff == nil)
        #expect(try row.flip?.isOn == true)
    }

    /// What the person set stays, through a count and through another date order.
    @Test func thePersonsAnswerIsNotSuggestedAway() async throws {
        try await send(to: Self.card)
        flow.setFlipsSigns(false, of: try row.account)
        await bench.counted()
        #expect(try row.flip?.isOn == false)
        try await send(to: Self.feed)
        flow.setCutoff(nil, of: try row.account)
        await bench.counted()
        #expect(try row.cutoff == nil)
        #expect(!flow.isStale)
    }

    /// The date order is changed before the new target was counted.
    @Test func anotherDateOrderBringsTheSuggestionToo() async throws {
        flow.choose(.account(path: Self.feed), for: try row.account)
        flow.readDates(as: "dmy")
        await bench.settled()
        #expect(try row.cutoff?.iso == "2026-12-03")
        #expect(!flow.isStale)
    }

    /// The server judges the signs of an account to create by the type the file gives, so it only
    /// suggests the flip (#111). It is asked about all the same, and the answer is what is sent.
    @Test(arguments: [true, false]) func aNewCardIsAskedAboutItsSigns(flips: Bool) async throws {
        bench.suggestOptions(ImportOptionsRule(reversedNew: ["credit_card"]))
        let account = try row.account
        flow.choose(.createNamed, for: account)
        flow.nameNew(account, "Example Card", type: "credit_card")
        await bench.counted()
        #expect(try row.account.sign.suspect == false)
        #expect(
            try row.flip
                == .init(
                    title: "Amounts look reversed for a credit card: flip their signs", isOn: true)
        )
        #expect(try row.hasDetails)
        if !flips {
            flow.setFlipsSigns(false, of: account)
            await bench.counted()
            #expect(try row.flip?.isOn == false)
        }
        // Another name for the same new card changes nothing of it.
        flow.nameNew(account, "Example Rewards Card", type: "credit_card")
        await bench.counted()
        #expect(try row.flip?.isOn == flips)
        flow.goOn()
        let words = "The amounts of the file's rows are imported with their signs flipped."
        #expect(flow.review?.lines.map(\.text).contains(words) == flips)
        flow.importNow()
        _ = try await bench.report()
        #expect(try imported()?["invert"] == .bool(flips))
        try bench.expectOneImportOfWhatWasCounted()
    }

    /// A new account whose signs are as they should be is not asked about.
    @Test func aNewAccountWithoutASuggestedFlipIsNotAsked() async throws {
        bench.suggestOptions(ImportOptionsRule(reversedNew: ["credit_card"]))
        let account = try row.account
        flow.choose(.createNamed, for: account)
        flow.nameNew(account, "Example Savings", type: "savings")
        await bench.counted()
        #expect(try row.flip == nil)
    }

    // MARK: A file that names its account

    private static let everyday = "Everyday Checking"

    /// A register whose account the server finds by its name, and which has a feed and reversed
    /// signs there: the first suggestion has options already.
    private func openRegister() async throws -> (ImportBench, () throws -> ImportAccountRow) {
        let bench = try await ImportBench()
        bench.suggestOptions(
            ImportOptionsRule(
                feeds: ["assets.everyday_checking": "2016-03-01", Self.feed: "2026-12-03"],
                reversed: ["assets.everyday_checking"], name: Self.everyday,
                recordedTarget: "assets.everyday_checking", recordedOrder: "mdy"))
        try await bench.open("Household.qif")
        let row = {
            try #require(bench.flow.accountRows.first { $0.id == Self.everyday })
        }
        #expect(try row().cutoff?.iso == "2016-03-01")
        #expect(try row().flip?.isOn == true)
        return (bench, row)
    }

    /// The options of the first suggestion are not those of the target that was kept.
    @Test func anotherDateOrderDoesNotBringBackTheFirstTargetsOptions() async throws {
        let (bench, row) = try await openRegister()
        let flow = bench.flow
        flow.choose(.account(path: "assets.savings"), for: try row().account)
        await bench.counted()
        #expect(try row().cutoff == nil && row().flip == nil)
        flow.readDates(as: "dmy")
        await bench.settled()
        #expect(flow.request.target(of: Self.everyday) == .account("assets.savings"))
        #expect(flow.request.cutoff(of: Self.everyday) == nil)
        #expect(!flow.request.flipsSigns(of: Self.everyday))
        #expect(!flow.isStale)
    }

    /// Nor do they stand in the way of what the server suggests for the new one.
    @Test func anotherDateOrderAsksForTheKeptTargetsOwnOptions() async throws {
        let (bench, row) = try await openRegister()
        let flow = bench.flow
        flow.choose(.account(path: Self.feed), for: try row().account)
        flow.readDates(as: "dmy")
        await bench.settled()
        #expect(try row().cutoff?.iso == "2026-12-03")
        #expect(!flow.request.flipsSigns(of: Self.everyday))
        #expect(!flow.isStale)
    }

    /// What the person set for the target that was kept stays.
    @Test func anotherDateOrderKeepsThePersonsOptions() async throws {
        let (bench, row) = try await openRegister()
        let flow = bench.flow
        flow.setCutoff(nil, of: try row().account)
        flow.setFlipsSigns(false, of: try row().account)
        await bench.counted()
        flow.readDates(as: "dmy")
        await bench.settled()
        #expect(try row().cutoff == nil)
        #expect(try row().flip?.isOn == false)
    }

    // MARK: A new account that is there already

    /// An earlier import made it, and it has a bank feed since. For an account to create the server
    /// suggests no cutoff.
    @Test func anAccountAnEarlierImportMadeHasItsFeedsCutoff() async throws {
        let made = "assets.example_bank"
        bench.suggestOptions(
            ImportOptionsRule(
                feeds: [made: "2026-12-03"], reversed: [made], made: ["Example Bank": made]))
        let account = try row.account
        flow.choose(.createNamed, for: account)
        flow.nameNew(account, "Example Bank", type: "credit_card")
        await bench.counted()
        #expect(flow.request.target(of: account.name) == .account(made))
        #expect(try row.cutoff?.iso == "2026-12-03")
        #expect(try row.flip?.isOn == true)
        let words = "Goes into \(made), which an earlier import made: nothing new is created"
        #expect(try row.outcome == words)
        // The name can still be changed, and the sentence stays through another count.
        #expect(try row.chosen == .createNamed && row.newName == "Example Bank")
        flow.setFlipsSigns(false, of: account)
        await bench.counted()
        #expect(try row.outcome == words)

        flow.goOn()
        flow.importNow()
        _ = try await bench.report()
        #expect(try imported()?["cutoff"] == "2026-12-03")
        #expect(try imported()?["invert"] == false)
        try bench.expectOneImportOfWhatWasCounted()
    }
}
