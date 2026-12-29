import Foundation
import Testing

@testable import PurserKit

/// An import is sent once, and only what was counted. When its answer is lost, the server is asked
/// what it has before anybody may send it again.
@MainActor @Suite(.serialized) struct ImportOnceTests {
    private let bench: ImportBench
    private var flow: ImportFlow { bench.flow }

    init() async throws {
        bench = try await ImportBench()
        try await bench.bankFile()
    }

    private var imports: Int { bench.sent("import").count }

    /// Lets every look at the server pass after the first, which comes at once.
    private func passLooks() async {
        for pause in ImportFlow.looks.dropFirst() { await bench.clock.pass(pause) }
    }

    @Test func twoClicksAreOneImport() async throws {
        flow.importNow()
        #expect(flow.isImporting && !flow.canImport && flow.isLocked)
        flow.importNow()
        flow.change { $0.closesClosed = true }
        flow.goBack()
        flow.reset()
        #expect(flow.step == .review && flow.source != nil)
        _ = try await bench.report()
        flow.importNow()
        #expect(imports == 1)
        try bench.expectOneImportOfWhatWasCounted()
    }

    @Test func aChangeHoldsTheImportUntilItIsCounted() async throws {
        let account = try #require(flow.base?.accounts.first)
        flow.choose(.createNamed, for: account)
        flow.nameNew(account, "Example Bank", type: "checking")
        #expect(flow.isStale && !flow.canImport)
        flow.importNow()
        #expect(imports == 0)
        await bench.counted()
        #expect(flow.canImport)
    }

    @Test func aCountWithoutAnAnswerHoldsTheImport() async throws {
        bench.failPreviews(true)
        flow.choose(.leaveOut, for: try #require(flow.base?.accounts.first))
        await bench.counted()
        #expect(flow.countFailure != nil && !flow.canImport)
    }

    @Test func aLostAnswerOfAnImportThatWentInIsReadBack() async throws {
        bench.lose(.after)
        flow.importNow()
        await eventually("the outcome") { flow.outcome != nil }
        #expect(
            flow.outcome
                == .landed([.init(id: "__default__", name: "The file's rows", numbers: ["3"])]))
        #expect(imports == 1)
        #expect(!flow.isUnfinished && !flow.canImport)
        // Asked with exactly what was imported.
        #expect(bench.sent("preview").last?.body == bench.sent("import").first?.body)
    }

    @Test func aLostImportIsOfferedAgainOnlyAfterTheServerSaysItHasNothing() async throws {
        bench.lose(.before)
        flow.importNow()
        await eventually("the doubt") { flow.doubt == .checking }
        #expect(!flow.canImport && flow.isLocked && flow.isUnfinished && flow.loss != nil)
        flow.importNow()
        flow.reset()
        #expect(imports == 1)
        await passLooks()
        await eventually("the answer") { flow.doubt == .absent }
        #expect(imports == 1)
        #expect(flow.canImport)

        bench.lose(nil)
        let looks = bench.sent("preview").count
        flow.importNow()
        #expect(try await bench.report().title == "Imported 3 new transactions")
        #expect(imports == 2)
        #expect(bench.sent("preview").count == looks + 1)
    }

    /// The server finished it after the last look: the second attempt finds it and sends nothing.
    @Test func anImportThatWentInLateIsNotSentAgain() async throws {
        bench.lose(.before)
        flow.importNow()
        await passLooks()
        await eventually("the answer") { flow.doubt == .absent }
        try await bench.finishLate()
        flow.importNow()
        await eventually("the outcome") { flow.outcome != nil }
        #expect(imports == 1)
        guard case .landed = flow.outcome else {
            Issue.record("not read back")
            return
        }
    }

    @Test func whileTheServerCannotSayThereIsNoImport() async throws {
        bench.lose(.after)
        bench.failPreviews(true)
        flow.importNow()
        await passLooks()
        await eventually("the answer") { if case .unknown = flow.doubt { true } else { false } }
        #expect(!flow.canImport && flow.isLocked)
        flow.importNow()
        #expect(imports == 1)
        bench.failPreviews(false)
        flow.checkAgain()
        await eventually("the outcome") { flow.outcome != nil }
        #expect(imports == 1)
    }

    /// A proxy's timeout is no word of the server's: the import may still run.
    @Test(arguments: [500, 502, 504, 408]) func aStatusThatSaysNothingIsADoubt(
        _ status: Int
    ) async throws {
        bench.refuse(status)
        flow.importNow()
        await eventually("the doubt") { flow.doubt == .checking }
        #expect(flow.importRefusal == nil && !flow.canImport)
    }

    @Test func aRefusedImportNeedsANewCount() async throws {
        bench.refuse(422)
        flow.importNow()
        await eventually("the refusal") { flow.importRefusal != nil }
        #expect(flow.importRefusal == "The books are closed.")
        #expect(flow.doubt == nil && !flow.canImport && !flow.isLocked)
        flow.importNow()
        #expect(imports == 1)
        bench.refuse(nil)
        flow.countAgain()
        await bench.settled()
        #expect(flow.canImport)
        flow.importNow()
        #expect(try await bench.report().title == "Imported 3 new transactions")
    }

    /// A second window, opened after the first was closed on its import.
    @Test func anotherWindowCountsAfterTheImportBeforeItEnded() async throws {
        let session = bench.session
        let other = ImportFlow(session: session, clock: bench.clock)
        await eventually("the lists") { !other.known.isEmpty }
        func countsDone() async {
            await eventually("an answer") { !other.isReading && !other.isCounting }
        }
        other.take(try #require(flow.source))
        await countsDone()
        other.choose(
            .account(path: "assets.savings"), for: try #require(other.base?.accounts.first))
        await bench.clock.pass(.milliseconds(300))
        await countsDone()
        other.goOn()
        #expect(other.canImport)

        session.imports.begin()
        #expect(other.waitsForAnotherImport && !other.canImport)
        session.imports.end()
        #expect(other.isStale && !other.canImport, "its count is from before that import")

        flow.countAgain()
        await bench.settled()
        flow.importNow()
        flow.close()
        await eventually("the end") { flow.source == nil }
        other.importNow()
        #expect(imports == 1)
        other.countAgain()
        await countsDone()
        #expect(other.isNothingNew && !other.canImport)
    }

    @Test func aClosedWindowKeepsNothing() async throws {
        flow.importNow()
        flow.close()
        #expect(flow.source != nil)
        await eventually("the end") { flow.source == nil }
        #expect(imports == 1 && flow.outcome == nil && flow.counted == nil && flow.base == nil)
    }

    @Test func aClosedWindowAsksNobodyAgain() async throws {
        bench.lose(.before)
        flow.importNow()
        await eventually("the next look") { bench.clock.waits == [.seconds(10)] }
        let looks = bench.sent("preview").count
        flow.close()
        #expect(flow.source == nil)
        await bench.clock.pass(.seconds(10))
        await eventually("the end") { bench.clock.waits.isEmpty }
        #expect(bench.sent("preview").count == looks && imports == 1)
    }

    // MARK: After a lost answer

    /// Nothing of the import, for now: the server may still be at it.
    private func loseTheImport() async throws {
        bench.lose(.before)
        flow.importNow()
        await passLooks()
        await eventually("the answer") { flow.doubt == .absent }
        bench.lose(nil)
        #expect(flow.lostName == "Example Bank export.csv")
    }

    /// Other dates are other rows to the server: the import before would be there a second time.
    @Test func anotherDateOrderDoesNotForgetALostImport() async throws {
        try await loseTheImport()
        flow.readDates(as: "dmy")
        await bench.settled()
        #expect(flow.step == .review && flow.canImport)
        #expect(flow.lostName != nil && flow.doubt == .absent)
        try await bench.finishLate()
        flow.importNow()
        await eventually("the outcome") { flow.outcome != nil }
        #expect(imports == 1)
        guard case .landed = flow.outcome else {
            Issue.record("not read back")
            return
        }
    }

    /// Asked again about the import before, the window keeps the count of the dates it shows.
    @Test func aLookAtTheLostImportLeavesTheNewCountAlone() async throws {
        try await loseTheImport()
        flow.readDates(as: "dmy")
        await bench.settled()
        let title = flow.review?.title
        flow.checkAgain()
        await passLooks()
        await eventually("the answer") { flow.doubt == .absent }
        #expect(flow.review?.title == title)
        #expect(flow.counted?.submission.dateOrder == "dmy")
    }

    /// Back to the start and the same file again is still that file.
    @Test func theSameFileAgainDoesNotForgetALostImport() async throws {
        try await loseTheImport()
        flow.reset()
        #expect(flow.source == nil && flow.isUnfinished)
        try await bench.bankFile()
        #expect(flow.lostName != nil)
        flow.reset()
        try await bench.open("Household.qif")
        #expect(flow.lostName == nil && flow.doubt == nil, "another file has no part in it")
    }

    // MARK: Going back

    /// A count that leads to Review does not, once the person went back.
    @Test func goingBackHoldsTheCountThatLeadsToReview() async throws {
        let bench = try await ImportBench()
        let flow = bench.flow
        try await bench.open("Household.quicken")
        let rows = try #require(flow.accountGroups.first).rows
        flow.choose(.leaveOut, for: rows[1].account)
        flow.choose(.create(type: "property"), for: rows[2].account)
        flow.goOn()
        flow.place(try #require(flow.categoryGroups.first?.rows.first).category, ":none")
        flow.goOn()
        flow.change { $0.setSymbol("EXPLAN", of: "EXAMPLE PLAN FUND") }
        flow.change { $0.setEntersPrices(true, of: "EXAMPLE PLAN FUND") }
        flow.goOn()
        #expect(flow.isCounting)
        flow.goBack()
        #expect(flow.step == .categories && !flow.isCounting)
        // Long enough for the answer that is no longer waited for.
        try await Task.sleep(for: .milliseconds(300))
        #expect(flow.step == .categories)
    }

    // MARK: Undo

    /// What stands to be undone may be what the import's rows stand on, also when the window has
    /// closed before the import ended.
    @Test func anImportThatEndsWithoutItsWindowSaysSo() async throws {
        var written = 0
        flow.mayHaveWritten = { written += 1 }
        flow.importNow()
        flow.close()
        await eventually("the end") { flow.source == nil }
        #expect(written == 1)
    }

    @Test func aRefusedImportWroteNothing() async throws {
        var written = 0
        flow.mayHaveWritten = { written += 1 }
        bench.refuse(422)
        flow.importNow()
        await eventually("the refusal") { flow.importRefusal != nil }
        #expect(written == 0)
    }
}
