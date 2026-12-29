import Foundation
import Synchronization
import Testing

@testable import PurserKit

/// The Reconcile sheet against a server that the test controls.
@MainActor @Suite(.serialized) struct ReconcileModelTests {
    /// Lists what it is told to, and adds up as the server does.
    private final class Server: PurserBackend {
        struct State {
            var items: [(id: String, day: String, amount: String, kind: String)] = [
                ("p1", "2026-12-26", "-10.00", "pending_at_bank"),
                ("m1", "2026-12-24", "-20.00", "manual_transaction"),
                ("t1", "2026-12-20", "5.0040", "transfer"),
            ]
            var online: JSONValue = .null
            var cleared = "100.0000"
            var asked: [JSONValue] = []
            var lists: [String?] = []
            var failure: (status: Int, detail: String)?
            /// The next lists do not load.
            var losesLists = false
            /// A card's statement shows what is owed.
            var isCard = false
            /// What is cleared by the time that a reconcile is saved.
            var clearedAtSave: String?
            var isHeld = false
            var held = 0
        }
        let state = Mutex(State())

        func send(_ request: APIRequest) async throws -> APIAnswer {
            if request.method == "POST" { state.withLock { $0.held += $0.isHeld ? 1 : 0 } }
            while state.withLock({ $0.isHeld }) && request.method == "POST" {
                try await Task.sleep(for: .milliseconds(2))
            }
            return try state.withLock { state in
                if request.path.hasSuffix("/not-cleared") {
                    let day = request.value("as_of")
                    state.lists.append(day)
                    if state.losesLists {
                        return .synthetic(Data(#"{"detail":"try later"}"#.utf8), status: 500)
                    }
                    let items = state.items.filter { $0.day <= day ?? "2026-12-26" }
                    return try .synthetic([
                        "as_of": .string(day ?? "2026-12-26"), "currency": "USD",
                        "cleared_balance": .string(state.cleared), "online_balance": state.online,
                        "items": .array(
                            items.map {
                                [
                                    "transaction_id": .string($0.id), "date": .string($0.day),
                                    "amount": .string($0.amount), "kind": .string($0.kind),
                                    "kind_label": "Kind", "payee": .string("Payee \($0.id)"),
                                ]
                            }),
                    ])
                }
                let body = request.json
                state.asked.append(body)
                if let failure = state.failure {
                    return .synthetic(
                        try Coding.encoder.encode(["detail": failure.detail]),
                        status: failure.status)
                }
                if body["dry_run"] == false, let now = state.clearedAtSave { state.cleared = now }
                let ids = (body["included_ids"]?.elements ?? []).compactMap(\.stringValue)
                let ticked = Money.known(
                    state.items.filter { ids.contains($0.id) }.compactMap { Money($0.amount) })
                let total = Money.known([Money(state.cleared)!, ticked])
                let printed = body["statement_balance"]!.stringValue.flatMap(Money.init)!
                let target = state.isCard ? printed.negated : printed
                return try .synthetic([
                    "as_of": body["as_of"]!, "cleared_balance": .string(state.cleared),
                    "included_total": .string(ticked.string), "included_count": .count(ids.count),
                    "ledger_balance": .string(total.string),
                    "target_balance": .string(target.string),
                    "adjustment": .string(Money.known([target, total.negated]).string),
                ])
            }
        }

        var asked: [JSONValue] { state.withLock(\.asked) }
        func ids(_ body: JSONValue?) -> [String] {
            (body?["included_ids"]?.elements ?? []).compactMap(\.stringValue)
        }
    }

    private let server = Server()
    private let values = OptionSamples.values

    private func online(_ balance: String, pending: Bool) {
        server.state.withLock {
            $0.online = [
                "balance": .string(balance), "statement_balance": .string(balance),
                "balance_date": "2026-12-25", "includes_pending": .bool(pending),
            ]
        }
    }

    private func model(_ more: [String: JSONValue] = ["feed_provider": "simplefin"]) throws
        -> ReconcileModel
    {
        let model = ReconcileModel(
            try OptionSamples.account("checking", more), writer: OptionSamples.writer(server),
            today: OptionSamples.today, pause: .zero)
        model.start()
        return model
    }

    private func ticked(_ model: ReconcileModel) -> [String]? {
        model.list?.items.filter(model.isTicked).map(\.id)
    }

    /// Presses the button that is there.
    private func save(_ model: ReconcileModel) async throws -> String {
        let difference = try #require(model.compared?.difference)
        return try await model.save(model.confirm(difference), values)
    }

    @Test func aPartOfACentIsRead() async throws {
        server.state.withLock { $0.items[0].amount = "-0.004" }
        let model = try model()
        await eventually("the list") { model.list != nil }
        let item = try #require(model.list?.items.first { $0.amount == Money("-0.004") })
        #expect(model.spoken(item, values).hasSuffix(", minus $0.0040"))
    }

    // MARK: What starts ticked

    @Test func onlyThePendingsOfABalanceThatIncludesThemStartTicked() async throws {
        online("90.00", pending: true)
        let model = try model()
        await eventually("the figures") { model.isCurrent }
        #expect(model.target == .online)
        #expect(ticked(model) == ["p1"])
        #expect(model.isSame)
        #expect(server.ids(server.asked.last) == ["p1"])
        // A statement does not include them.
        model.target = .statement
        #expect(ticked(model) == [])
    }

    @Test func nothingStartsTickedForAPostedBalance() async throws {
        online("100.00", pending: false)
        let model = try model()
        await eventually("the figures") { model.isCurrent }
        #expect(model.allTicked == false && model.isSame)
        #expect(server.asked.last?["included_ids"] == [], "the list is named even when it is empty")
        #expect(server.asked.last?["as_of"] == "2026-12-25", "the day of the bank's balance")
    }

    @Test func aFirstReconcileWithoutAFeedStartsTicked() async throws {
        let model = try model([:])
        await eventually("the figures") { model.figures != nil }
        #expect(model.target == .statement && model.allTicked == true)
        model.tick(["m1"], false)
        #expect(model.allTicked == nil)
        // The person's answer stays with a list of another day.
        model.endingDate = try #require(LedgerDay("2026-12-24"))
        await eventually("the other list") { model.list?.items.count == 2 }
        #expect(ticked(model) == ["t1"])
        // A later one starts empty.
        let later = try self.model(["last_reconciled_on": "2026-11-30"])
        await eventually("the list") { later.list != nil }
        #expect(later.allTicked == false)
    }

    // MARK: Figures

    @Test func nothingIsComparedBeforeABalanceIsTyped() async throws {
        let model = try model([:])
        await eventually("Purser's side") { model.figures != nil }
        #expect(model.compared == nil && !model.isCurrent)
        #expect(model.figures?.total == Money("75.004"))
        model.endingBalance = Money("75.00")
        await eventually("the comparison") { model.isCurrent }
        #expect(!model.isSame)
        #expect(model.compared?.difference == Money("-0.004"))
        // Less than a cent is not nothing.
        let difference = model.compared?.difference
        #expect(model.money(difference, values) == "-$0.0040")
        #expect(server.asked.last?["statement_balance"] == "75.00")
    }

    @Test func everyChangeAsksAndNothingIsSavedMeanwhile() async throws {
        online("100.00", pending: false)
        let model = try model()
        await eventually("the figures") { model.isCurrent }
        let before = model.figures
        server.state.withLock { $0.isHeld = true }
        model.tick(["m1"], true)
        #expect(!model.isCurrent && model.figures == before, "the last figures stay")
        let asked = server.asked.count
        await eventually("the question") { server.state.withLock(\.held) == 1 }
        // While it is answering, several changes become one more question.
        model.tick(["t1"], true)
        model.tick(["p1"], true)
        try await Task.sleep(for: .milliseconds(20))
        server.state.withLock { $0.isHeld = false }
        await eventually("the last answer") { model.isCurrent }
        #expect(server.asked.dropFirst(asked).map(server.ids) == [["m1"], ["p1", "m1", "t1"]])
        #expect(server.ids(server.asked.last) == ["p1", "m1", "t1"])
        #expect(model.figures?.tickedCount == 3)
    }

    // MARK: Saving

    @Test func doneMakesTheCallThatTheFiguresAnswer() async throws {
        online("80.00", pending: false)
        let model = try model()
        await eventually("the figures") { model.isCurrent }
        #expect(!model.isSame)
        model.tick(["m1"], true)
        await eventually("the figures") { model.isCurrent }
        #expect(model.isSame)
        let shown = try #require(server.asked.last)
        #expect(try await save(model) == "Reconciled to $80.00 as of Dec 25, 2026.")
        let saved = try #require(server.asked.last)
        #expect(shown["dry_run"] == true && saved["dry_run"] == false)
        #expect(saved.with(["dry_run": true]) == shown)
    }

    @Test func aDifferenceIsRecordedAsAnAdjustment() async throws {
        online("116.77", pending: false)
        let model = try model()
        await eventually("the figures") { model.isCurrent }
        #expect(
            try await save(model)
                == "Reconciled to $116.77 as of Dec 25, 2026. Adjustment recorded: $16.77.")
    }

    // MARK: Refusals

    @Test func aRefusalThatNamesATickedOneReadsTheListAgain() async throws {
        online("100.00", pending: false)
        let model = try model()
        await eventually("the figures") { model.isCurrent }
        let lists = server.state.withLock(\.lists).count
        server.state.withLock {
            $0.failure = (422, "a.b does not list these as not cleared: m1")
        }
        model.tick(["m1"], true)
        // It reads once, and says it when the server refuses again.
        await eventually("the words") { model.problem != nil }
        #expect(model.problem == "The list has changed. Check the figures again.")
        #expect(server.state.withLock(\.lists).count == lists + 1)
        #expect(!model.isCurrent)
        server.state.withLock { $0.failure = nil }
        model.tick(["m1"], false)
        await eventually("the figures") { model.isCurrent }
    }

    @Test func anotherRefusalIsSaidInItsWords() async throws {
        online("100.00", pending: false)
        let model = try model()
        await eventually("the figures") { model.isCurrent }
        let lists = server.state.withLock(\.lists).count
        server.state.withLock { $0.failure = (422, "the account is closed") }
        model.tick(["m1"], true)
        await eventually("the words") { model.problem != nil }
        #expect(model.problem?.lowercased().contains("the account is closed") == true)
        #expect(server.state.withLock(\.lists).count == lists)
        server.state.withLock { $0.failure = nil }
        model.tryAgain()
        await eventually("the figures") { model.isCurrent }
    }

    @Test func aDayAheadIsNotAsked() async throws {
        let model = try model([:])
        await eventually("the figures") { model.figures != nil }
        model.endingDate = OptionSamples.today.adding(days: 1)
        #expect(model.problem == "The ending date is in the future.")
        #expect(model.list != nil && !model.isCurrent)
        #expect(server.state.withLock(\.lists) == [nil])
        model.endingDate = OptionSamples.today
        model.endingBalance = Money("1.00")
        await eventually("the figures") { model.isCurrent }
    }

    /// November's list says nothing of December.
    @Test func aListOfAnotherDayIsNeverReconciled() async throws {
        let model = try model([:])
        await eventually("the list") { model.list != nil }
        model.endingDate = try #require(LedgerDay("2026-12-20"))
        model.endingBalance = Money("105.0040")
        await eventually("the figures") { model.isCurrent && model.isSame }
        server.state.withLock { $0.losesLists = true }
        model.endingDate = try #require(LedgerDay("2026-12-24"))
        await eventually("the words") { model.problem != nil }
        let asked = server.asked.count
        let words = model.problem
        model.endingBalance = Money("85.00")
        model.tick(["t1"], false)
        try await Task.sleep(for: .milliseconds(60))
        #expect(!model.isCurrent && model.problem == words && server.asked.count == asked)
        #expect(model.figures == nil && model.compared == nil)
        #expect(throws: (any Error).self) { try model.confirm(model.compared?.difference) }
        server.state.withLock { $0.losesLists = false }
        model.tryAgain()
        await eventually("the figures") { model.isCurrent }
        #expect(model.list?.asOf == LedgerDay("2026-12-24"))
        #expect(server.asked.last?["as_of"] == "2026-12-24")
    }

    @Test func aDayAheadIsSaidUntilItChanges() async throws {
        let model = try model([:])
        await eventually("the figures") { model.figures != nil }
        model.endingDate = OptionSamples.today.adding(days: 1)
        model.endingBalance = Money("75.0040")
        model.tick(["m1"], false)
        #expect(model.problem == "The ending date is in the future.")
        model.endingDate = OptionSamples.today
        #expect(model.problem == nil)
        await eventually("the figures") { model.isCurrent }
    }

    /// It may wait for another change of the window: what was pressed is what is sent.
    @Test func whatIsSentIsWhatWasPressed() async throws {
        online("80.00", pending: false)
        let model = try model()
        await eventually("the figures") { model.isCurrent }
        let named = try #require(Money("-20.00"))
        #expect(throws: CancellationError.self) { try model.confirm() }
        let confirmed = try model.confirm(named)
        model.tick(["m1"], true)
        await eventually("the figures") { model.isCurrent && model.isSame }
        #expect(
            try await model.save(confirmed, values)
                == "Reconciled to $80.00 as of Dec 25, 2026. Adjustment recorded: -$20.00.")
        #expect(server.asked.last?["included_ids"] == [])
        // The figures moved under the same question: nobody saw what it would record now.
        let next = try model.confirm()
        server.state.withLock { $0.cleared = "90.0000" }
        model.tick(["t1"], true)
        await eventually("the figures") { model.isCurrent }
        model.tick(["t1"], false)
        await eventually("the figures") { model.isCurrent && !model.isSame }
        let asked = server.asked.count
        await #expect(throws: ReconcileModel.ListChanged.self) {
            try await model.save(next, values)
        }
        #expect(server.asked.count == asked)
    }

    /// The server turns the sign, as it does for the web: the app sends what the statement prints.
    @Test func whatACardOwesIsTypedAsPrinted() async throws {
        server.state.withLock {
            $0.isCard = true
            $0.cleared = "-502.0100"
        }
        let model = ReconcileModel(
            try OptionSamples.account("credit_card", ["last_reconciled_on": "2026-11-30"]),
            writer: OptionSamples.writer(server), today: OptionSamples.today, pause: .zero)
        model.start()
        await eventually("the list") { model.list != nil }
        model.endingBalance = Money("502.01")
        await eventually("the figures") { model.isCurrent }
        #expect(server.asked.last?["statement_balance"] == "502.01")
        #expect(model.isSame && model.compared?.target == Money("-502.01"))
        #expect(try await save(model) == "Reconciled to -$502.01 as of Dec 26, 2026.")
    }

    /// Something cleared between the figures and Done: what the server recorded is said.
    @Test func whatWasRecordedIsTheServersAnswer() async throws {
        online("100.00", pending: false)
        let model = try model()
        await eventually("the figures") { model.isCurrent && model.isSame }
        server.state.withLock { $0.clearedAtSave = "98.50" }
        #expect(
            try await save(model)
                == "Reconciled to $100.00 as of Dec 25, 2026. Adjustment recorded: $1.50.")
    }

    // MARK: Words

    @Test func anItemReadsByItsPayeeOrItsOtherAccount() throws {
        func name(_ more: [String: JSONValue]) throws -> String {
            let item: [String: JSONValue] = [
                "transaction_id": "x", "date": "2026-12-01", "amount": "-5.00", "kind": "transfer",
                "kind_label": "Transfer",
            ]
            return try JSONValue.object(item.merging(more) { $1 }).decode(Reconcile.Item.self).name
        }
        #expect(try name(["payee": "Contoso", "transfer_account": "Savings"]) == "Contoso")
        #expect(try name(["transfer_account": "Savings"]) == "Transfer to Savings")
        #expect(
            try name(["transfer_account": "Savings", "amount": "5.00"]) == "Transfer from Savings")
        #expect(try name(["payee": " ", "description": "CHECK 12"]) == "CHECK 12")
        #expect(try name([:]) == "Transfer")
    }

    @Test func theListSaysItsDay() async throws {
        let model = try model([:])
        await eventually("the list") { model.list != nil }
        #expect(model.listWords(values) == "3 dated on or before Dec 26")
        model.endingDate = try #require(LedgerDay("2025-12-01"))
        await eventually("the other list") { model.list?.items.isEmpty == true }
        #expect(
            model.listWords(values) == "No transactions to clear on or before Dec 1, 2025.")
    }
}

extension Money {
    fileprivate static func known(_ amounts: [Money]) -> Money { sum(amounts)! }
}
