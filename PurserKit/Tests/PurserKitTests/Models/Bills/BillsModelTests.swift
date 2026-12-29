import Foundation
import Testing

@testable import PurserKit

/// The page's reads and changes, without a window.
@MainActor @Suite struct BillsModelTests {
    /// The server: the synthetic one, whose list a test can change.
    private final class Server: PurserBackend {
        let requests = FakeBackend()
        let synthetic = SyntheticBackend(rows: 10)

        init() {
            requests.answer { [synthetic] request in
                request.method == "GET" || request.path.hasSuffix("match-preview")
                    ? try await synthetic.send(request)
                    : APIAnswer(
                        status: 200,
                        body: Data(
                            #"{"id":"new","status":"expected","created":1,"refreshed":2}"#.utf8))
            }
        }

        func send(_ request: APIRequest) async throws -> APIAnswer {
            try await requests.send(request)
        }

        var writes: [String] {
            requests.requests.filter { $0.method != "GET" }.map { "\($0.method) \($0.path)" }
        }
    }

    private let server = Server()
    private let model: BillsModel

    init() {
        let reads = Reads(backend: server, socket: nil)
        model = BillsModel(
            client: PurserClient(server), reads: reads, values: BillsSamples.values)
    }

    private func read() async {
        await eventually("the list") {
            model.hasRead && !model.categories.isEmpty && !model.rows.isEmpty
                && model.suggestions > 0
        }
    }

    private var schedules: [BillsRow] { model.rows.flatMap { $0.children ?? [] } }

    private func row(_ name: String) throws -> BillsRow {
        try #require(schedules.first { $0.cells.name == name })
    }

    @Test func thePageIsAccountsWithTheirSchedules() async throws {
        #expect(model.emptyWords == nil, "nothing is said while it is read")
        await read()
        #expect(
            model.rows.map(\.cells.name) == [
                "Checking", "Example Card", "Joint Checking", "Mortgage", "Savings",
            ])
        #expect(Set(schedules.map(\.id)).count == schedules.count)
        #expect(schedules.allSatisfy { $0.cells.status == "Active" })
        // Every category reads as its name, and never as a path.
        #expect(!schedules.contains { $0.cells.category.contains(".") })
        #expect(try row("Landlord LLC").children?.map(\.cells.name) == ["Loading…"])
    }

    @Test func anotherStatusIsAnotherList() async throws {
        await read()
        model.show(.paused)
        #expect(model.rows.isEmpty)
        #expect(model.emptyWords == nil)
        await read()
        #expect(schedules.map(\.cells.name) == ["Example Gym"])
        model.show(.ended)
        await read()
        #expect(schedules.map(\.cells.status) == ["Ended"])
    }

    @Test func anOpenRowReadsItsOccurrences() async throws {
        await read()
        let payment = try row("Transfer to Example Card")
        let id = try #require(payment.schedule?.schedule.id)
        model.open(id)
        await eventually("its occurrences") {
            schedules.first { $0.id == payment.id }?.children?.first?.occurrence != nil
        }
        // Under both accounts, each with its own sign.
        let both = schedules.filter { $0.schedule?.schedule.id == id }
            .compactMap(\.children?.first)
        #expect(both.count == 2)
        #expect(both[0].money == both[1].money?.negated)
        #expect(Set(both.map(\.id)).count == 2)
        #expect(both.allSatisfy { $0.cells.category.hasPrefix("statement · closed ") })
        model.close(id)
        #expect(try row("Transfer to Example Card").children?.map(\.cells.name) == ["Loading…"])
    }

    @Test func matchedOccurrencesAreFoldedAway() async throws {
        await read()
        let exxon = try row("Exxon")
        model.open(try #require(exxon.schedule?.schedule.id))
        await eventually("its occurrences") { (try? row("Exxon"))?.children?.count == 2 }
        let matched = try #require(try row("Exxon").children?.last)
        #expect(matched.spoken == "Recently matched occurrences, 1, up to 50")
        #expect(matched.children?.count == 1)
    }

    @Test func theSearchFindsNamesCategoriesAndMemos() async throws {
        await read()
        model.search = "landlord"
        #expect(schedules.map(\.cells.name) == ["Landlord LLC"])
        #expect(model.rows.first?.cells.category == "1 scheduled")
        model.search = "studio RENT"
        #expect(schedules.map(\.cells.name) == ["Alder Studio Rentals"], "its memo")
        model.search = "no such thing"
        #expect(model.rows.isEmpty)
        #expect(model.emptyWords == "No scheduled transactions match “no such thing”.")
    }

    @Test func eachChangeIsOneRequest() async throws {
        await read()
        let schedule = try #require(try row("Landlord LLC").schedule).schedule
        let occurrence = BillsSamples.occurrence()
        try await model.change(schedule, .pause)
        try await model.change(schedule, .resume)
        try await model.change(schedule, .end)
        #expect(try await model.enter(occurrence), "it waits for a review")
        try await model.skip(occurrence)
        try await model.reset(occurrence)
        #expect(
            try await model.detect() == "Detection found 1 new suggestion and refreshed 2.")
        #expect(try await model.save(model.newForm(today: BillsSamples.today)) == "new")
        #expect(
            server.writes == [
                "POST /schedules/\(schedule.id)/pause", "POST /schedules/\(schedule.id)/resume",
                "POST /schedules/\(schedule.id)/end", "POST /expected/t1/enter",
                "POST /expected/t1/skip", "POST /transactions/t1/reset-instance",
                "POST /schedules/detect", "POST /schedules",
            ])
        // The page shows what came of it without a live connection too.
        await eventually("the list again") { server.requests.reads("/schedules") > 1 }
    }

    @Test func aNewFormStartsOnTheAccountInHand() async throws {
        await read()
        #expect(model.newForm(today: BillsSamples.today).account == "assets.checking")
        let savings = try #require(model.accounts.first { $0.name == "Savings" })
        #expect(
            model.newForm(today: BillsSamples.today, on: savings.id).account == "assets.savings")
    }

    @Test func aChangedRowGlowsUnderEveryAccount() async throws {
        await read()
        var lit: Set<String> = []
        model.onGlow = { if $1 { lit.formUnion($0) } }
        let changed = Mutexed(false)
        server.requests.answer { [synthetic = server.synthetic] request in
            let answer = try await synthetic.send(request)
            guard request.path == "/schedules", changed.value else { return answer }
            let text = String(decoding: answer.body, as: UTF8.self)
                .replacing(#""amount":"-1700.0000""#, with: #""amount":"-1710.0000""#)
            return .synthetic(Data(text.utf8))
        }
        changed.value = true
        model.tryAgain()
        await eventually("the glow") { lit.count == 2 }
        #expect(
            Set(schedules.filter { lit.contains($0.id) }.map(\.cells.name))
                == ["Transfer to Mortgage", "Transfer from Checking"])
        #expect(try row("Transfer to Mortgage").cells.amount == "-$1,710.00")
        #expect(model.change(on: try row("Transfer to Mortgage")) == "was -$1,700.00")
        #expect(model.change(on: try row("Landlord LLC")) == nil)
    }

    @Test func aListThatCannotBeReadSaysWhy() async throws {
        server.requests.answer(#"{"detail":"The database is busy."}"#, status: 503)
        let reads = Reads(backend: server, socket: nil)
        let model = BillsModel(
            client: PurserClient(server), reads: reads, values: BillsSamples.values)
        await eventually("the reason") { model.emptyWords != nil }
        #expect(model.rows.isEmpty)
    }
}

/// A flag that a backend's closure may read.
final class Mutexed: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Bool
    init(_ value: Bool) { stored = value }
    var value: Bool {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
