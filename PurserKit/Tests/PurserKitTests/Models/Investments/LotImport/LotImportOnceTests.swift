import Foundation
import Synchronization
import Testing

@testable import PurserKit

/// An import of lots goes in once and as it was previewed, whatever becomes of its answer.
@MainActor @Suite(.serialized) final class LotImportOnceTests {
    private let clock = TestClock()

    private func open(_ server: LotServer, _ file: String = "lots") async throws -> LotImportModel {
        let session = AppSession(household: server.backend)
        session.start()
        await eventually("the session") { session.today != nil && !session.accounts.isEmpty }
        let model = try #require(
            LotImportModel(account: TaxModelTests.taxable, session: session, clock: clock))
        model.read(try #require(SyntheticInvestmentsTax.files[file]), named: "\(file).csv")
        await eventually("the answer") { !model.isReading }
        return model
    }

    /// The minute and more in which the server is asked what it has.
    private func looksEnd(_ model: LotImportModel) async throws {
        await eventually("the question") { model.isChecking }
        for _ in 0..<200 where model.isChecking {
            clock.advance(by: .seconds(60))
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(!model.isChecking)
    }

    // MARK: The preview is what goes in

    @Test func aPreviewThatChangedIsShownAndNotImported() async throws {
        let server = LotServer(.refuses)
        let model = try await open(server)
        var written = 0
        model.mayHaveWritten = { written += 1 }
        model.importNow()
        await eventually("the new preview") { !model.isImporting && !model.isReading }
        #expect(model.notice == "Changed since the preview. Check it again.")
        #expect(model.outcome == nil && model.canImport && server.imports.count == 1)
        #expect(written == 0, "the server wrote nothing")
    }

    /// The server's hash of a file leaves the day out, so it would not notice another one.
    @Test func thePreviewsDayIsImportedAlsoAfterMidnight() async throws {
        let server = LotServer(.isLost)
        server.change { answer, _ in answer["as_of"] = "2026-12-25" }
        let model = try await open(server)
        #expect(model.status == "Lots as of Dec 25, 2026")
        #expect(model.asOf == LedgerDay("2026-12-25"), "the day that would go in")
        #expect(server.previews.last?["as_of"] == nil)
        model.importNow()
        try await looksEnd(model)
        #expect(server.imports.map { $0["as_of"] } == ["2026-12-25"])
        // The server is asked about the same import.
        #expect(server.previews.dropFirst().allSatisfy { $0["as_of"] == "2026-12-25" })
        // Today can still be chosen, and is asked for.
        let asked = server.previews.count
        model.choose(asOf: try #require(LedgerDay("2026-12-26")))
        await eventually("another preview") { server.previews.count == asked + 1 }
    }

    // MARK: A lost answer

    @Test func whatIsLostMayHaveWrittenBeforeAnybodyKnows() async throws {
        let model = try await open(LotServer(.isLost))
        var written = 0
        model.mayHaveWritten = { written += 1 }
        model.importNow()
        await eventually("the question") { model.isChecking }
        #expect(written == 1)
    }

    @Test(arguments: [SyntheticScene.investmentsTax, .lostLots])
    func whatWentInHasWritten(_ scene: SyntheticScene) async throws {
        let session = await HoldingsModelTests.household(scene)
        let model = try #require(LotImportModel(account: TaxModelTests.taxable, session: session))
        model.read(try #require(SyntheticInvestmentsTax.files["sale"]), named: "sale.csv")
        await eventually("the preview") { model.canImport }
        var written = 0
        model.mayHaveWritten = { written += 1 }
        model.importNow()
        await eventually("the import") { model.outcome != nil }
        // A lost answer says so twice: a change may come between.
        #expect(written == (scene == .lostLots ? 2 : 1))
    }

    @Test func anImportThatIsNotInYetMayStillGoIn() async throws {
        let server = LotServer(.isLost)
        let model = try await open(server)
        model.importNow()
        await eventually("the question") { model.isChecking }
        #expect(!model.canImport && model.isLocked)
        try await looksEnd(model)
        #expect(model.notice?.contains("may still go in") == true)
        #expect(model.notice?.contains("did not go in") == false)
        #expect(model.outcome == nil && model.canImport && server.imports.count == 1)
        // It does, and that is seen whether the person asks or imports again.
        #expect(model.canCheckAgain)
    }

    @Test(arguments: [false, true])
    func whatWentInLaterIsNotSentAgain(_ importsAgain: Bool) async throws {
        let server = LotServer(.isLost)
        let hasLanded = Mutex(false)
        server.change { answer, _ in
            if hasLanded.withLock({ $0 }) { answer["repeat_of"] = "new" }
        }
        let model = try await open(server)
        model.importNow()
        try await looksEnd(model)
        hasLanded.withLock { $0 = true }
        if importsAgain { model.importNow() } else { model.checkAgain() }
        await eventually("what became of it") { model.outcome != nil }
        #expect(
            model.outcome
                == "The lots were imported, as of Dec 26, 2026. Skipped EXIN, EXOL.")
        #expect(server.imports.count == 1)
    }

    /// The last list was the same as this file, and now another list is the last.
    @Test func anotherImportMeanwhileIsNotThisOne() async throws {
        let server = LotServer(.isLost)
        server.change { answer, imports in answer["repeat_of"] = imports == 0 ? "old" : .null }
        let model = try await open(server)
        model.importNow()
        try await looksEnd(model)
        #expect(model.outcome == nil && model.notice?.contains("may still go in") == true)
    }

    // MARK: Columns

    /// The server uses a column it knows whether or not it is named, so it cannot be left out.
    @Test func aColumnTheServerFoundCannotBeNone() async throws {
        let server = LotServer(.refuses)
        server.change { answer, _ in
            guard case .object(var detail) = answer["detail"] else { return }
            detail["detected"] = ["cost_basis": "Paid"]
            answer["detail"] = .object(detail)
        }
        let model = try await open(server, "columns")
        #expect(model.showsColumns && model.chosen[.cost] == "Paid")
        #expect(!model.offersNone(for: .cost) && model.offersNone(for: .symbol))
        model.choose(nil, for: .cost)
        #expect(model.chosen[.cost] == "Paid")
        model.choose("Held", for: .cost)
        #expect(model.chosen[.cost] == "Held")
    }
}

/// The synthetic server, whose imports write nothing and whose previews a test can change.
@MainActor private final class LotServer {
    enum End: Sendable {
        /// It finds the holdings changed since the preview.
        case refuses
        /// The connection drops.
        case isLost
    }
    typealias Change = @Sendable (_ answer: inout [String: JSONValue], _ imports: Int) -> Void

    private struct State {
        var previews: [JSONValue] = []
        var imports: [JSONValue] = []
        var change: Change = { _, _ in }
    }

    let backend = SyntheticBackend(rows: 200, scene: .investmentsTax)
    private let state = Shared()

    private final class Shared: Sendable { let value = Mutex(State()) }

    var previews: [JSONValue] { state.value.withLock { $0.previews } }
    /// What was sent to be written.
    var imports: [JSONValue] { state.value.withLock { $0.imports } }
    /// What a preview says instead of what was recorded.
    func change(_ change: @escaping Change) { state.value.withLock { $0.change = change } }

    init(_ end: End) {
        let path = "/accounts/\(TaxModelTests.taxable)/lot-imports"
        let usual = backend.handler(of: "/accounts/{id}/lot-imports")
        backend.answer(path) { [state] request in
            guard let usual, case .data(let data, let type) = request.body,
                case .object(var body) = try Coding.decoder.decode(JSONValue.self, from: data)
            else { throw SyntheticRefusal.unanswered(request) }
            let isPreview = body["dry_run"] == true
            state.value.withLock {
                if isPreview {
                    $0.previews.append(.object(body))
                } else {
                    $0.imports.append(.object(body))
                }
            }
            guard isPreview else {
                if end == .isLost { throw PurserError.unreachable("The connection was lost.") }
                return .synthetic(
                    Data(#"{"detail":{"code":"preview_stale","message":"changed"}}"#.utf8),
                    status: 409)
            }
            // The day is the test's to say.
            body["as_of"] = nil
            let asked = APIRequest(
                method: request.method, path: request.path,
                body: .data(
                    try Coding.encoder.encode(JSONValue.object(body)), contentType: type))
            let answer = try usual(asked)
            guard case .object(var said) = try answer.decode(JSONValue.self) else { return answer }
            let (change, imports) = state.value.withLock { ($0.change, $0.imports.count) }
            change(&said, imports)
            return .synthetic(
                try Coding.encoder.encode(JSONValue.object(said)), status: answer.status)
        }
    }
}
