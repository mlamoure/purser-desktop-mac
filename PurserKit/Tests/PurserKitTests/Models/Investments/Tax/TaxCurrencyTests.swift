import Foundation
import Synchronization
import Testing

@testable import PurserKit

/// The tax reads name no currency: it is that of the accounts, and never taken for dollars.
@MainActor @Suite(.serialized) struct TaxCurrencyTests {
    nonisolated private static let brokerage = "285376b8-fb4e-53ed-8bb5-9dab6baf6652"
    nonisolated private static let index = "19e8165c-eaee-43a2-b269-8cd340abe90a"
    /// The taxable accounts of the household.
    nonisolated private static let taxable = [
        brokerage, index, "9e82a772-54db-42bd-ad0d-02cd884ed40d",
    ]

    /// The household with these accounts in other currencies. Those in `closed` are only on the
    /// list that has the closed ones, and what `refuses` says is not answered.
    private func household(
        _ currencies: [String: String], closed: Set<String> = [],
        refuses: @escaping @Sendable (APIRequest) -> Bool = { _ in false },
        prepare: (SyntheticBackend) throws -> Void = { _ in }
    ) async throws -> AppSession {
        let backend = SyntheticBackend(rows: 60, scene: .investmentsTax)
        @Sendable func changed(_ account: JSONValue) -> JSONValue {
            guard let currency = account["id"]?.stringValue.flatMap({ currencies[$0] }) else {
                return account
            }
            return account.with(["currency": .string(currency)])
        }
        let list = try #require(backend.handler(of: "/accounts"))
        backend.answer("/accounts") { request in
            if refuses(request) { throw SyntheticRefusal.unanswered(request) }
            let all = try list(request).decode(JSONValue.self).elements.map(changed)
            let isWhole = request.query.contains { $0.name == "include_closed" }
            return try .synthetic(
                .array(all.filter { isWhole || !closed.contains($0["id"]?.stringValue ?? "") }))
        }
        for id in Self.taxable {
            let one = try #require(backend.handler(of: "/accounts/\(id)"))
            backend.answer("/accounts/\(id)") { request in
                if refuses(request) { throw SyntheticRefusal.unanswered(request) }
                return try .synthetic(changed(try one(request).decode(JSONValue.self)))
            }
        }
        try prepare(backend)
        let session = AppSession(household: backend)
        session.start()
        await eventually("the session") { session.today != nil && !session.accounts.isEmpty }
        return session
    }

    private func tax(_ session: AppSession, account: String? = nil) async throws -> TaxModel {
        let model = try #require(
            TaxModel(
                account: account, choices: InvestmentChoices(preferences: MemoryDefaults()),
                session: session))
        model.start()
        await eventually("the tax view") {
            !model.unsoldRows.isEmpty && !model.soldRows.isEmpty && !model.isStale
        }
        return model
    }

    private func everyOne(in currency: String) -> [String: String] {
        Dictionary(uniqueKeysWithValues: Self.taxable.map { ($0, currency) })
    }

    // MARK: The tax view

    /// The retirement accounts are in dollars, and are none of its business.
    @Test func itIsTheOneTheTaxableAccountsShare() async throws {
        let model = try await tax(try await household(everyOne(in: "EUR")))
        await eventually("the currency") { model.currency == "EUR" }
        #expect(model.figures[0].tile.value == "+€1,491.60")
        #expect(model.unsoldRows.first?.cells[.value]?.text.hasPrefix("€") == true)
    }

    @Test func thereIsNoneWhereTheyDiffer() async throws {
        let session = try await household([Self.brokerage: "EUR"])
        let model = try await tax(session)
        // The account's own page knows it.
        let own = try await tax(session, account: Self.brokerage)
        await eventually("the accounts") { own.currency == "EUR" }
        #expect(own.unsoldRows.first?.cells[.value]?.text.hasPrefix("€") == true)
        #expect(model.currency == Values.unknownCurrency)
        #expect(model.figures[0].tile.value == "+1,491.60")
    }

    @Test func aClosedAccountsSalesCountToo() async throws {
        let session = try await household(
            everyOne(in: "EUR"), closed: [Self.brokerage])
        #expect(session.account(Self.brokerage) == nil)
        let model = try await tax(session)
        await eventually("the currency") { model.currency == "EUR" }
    }

    /// Before the accounts are read nothing passes for dollars.
    @Test func itIsNotGuessed() async throws {
        let session = try await household([:]) { request in
            request.query.contains { $0.name == "include_closed" }
                || request.path == "/accounts/\(Self.brokerage)"
        }
        for account in [nil, Self.brokerage] {
            let model = try await tax(session, account: account)
            #expect(model.currency == Values.unknownCurrency)
            #expect(model.figures.allSatisfy { !$0.tile.value.contains("$") })
        }
    }

    // MARK: Another group

    /// Closed until the test lets the answers through.
    private final class Gate: Sendable {
        private let open = Mutex(false)
        var isOpen: Bool {
            get { open.withLock { $0 } }
            set { open.withLock { $0 = newValue } }
        }
    }

    /// One choice's accounts are in euros and the next one's in dollars. What `waits` says of the
    /// next one is not answered until the gate is open.
    private func twoGroups(
        waits: @escaping @Sendable (String) -> Bool, gate: Gate
    ) async throws -> (model: TaxModel, choices: InvestmentChoices) {
        let session = try await household(
            [Self.brokerage: "EUR"],
            prepare: { backend in
                for path in [
                    "/investments/tax", "/investments/tax/sales", "/investments/tax/unsold",
                ] {
                    let usual = try #require(backend.handler(of: path))
                    backend.answer(path) { request in
                        let isNext = request.query.contains { $0.name == "group" }
                        if isNext, waits(path), !gate.isOpen {
                            throw SyntheticRefusal.unanswered(request)
                        }
                        let answer = try usual(request).decode(JSONValue.self)
                        let own = isNext ? Self.index : Self.brokerage
                        let accounts = (answer["accounts"]?.elements ?? [])
                            .filter { $0["account_id"]?.stringValue == own }
                        return try .synthetic(answer.with(["accounts": .array(accounts)]))
                    }
                }
            })
        let choices = InvestmentChoices(preferences: MemoryDefaults())
        let model = try #require(TaxModel(choices: choices, session: session))
        model.start()
        await eventually("the euros") {
            model.listsAreComplete && model.currency == "EUR" && model.unsoldCurrency == "EUR"
                && model.soldCurrency == "EUR"
        }
        return (model, choices)
    }

    /// The summary of the next group is here before its lists: the rows of the one before keep the
    /// sign they had.
    @Test func eachTableHasTheCurrencyOfItsOwnAnswer() async throws {
        let gate = Gate()
        let (model, choices) = try await twoGroups(
            waits: { $0 != "/investments/tax" }, gate: gate)
        choices.group = "brokerage"
        await eventually("the next summary") { model.currency == "USD" }
        #expect(model.figures[0].tile.value.hasPrefix("+$"))
        #expect(model.turningLong.first?.cells[.gain]?.text.contains("$") == true)
        #expect(model.unsoldCurrency == "EUR" && model.soldCurrency == "EUR")
        #expect(model.unsoldRows.first?.cells[.value]?.text.hasPrefix("€") == true)
        #expect(model.soldRows.first?.cells[.proceeds]?.text.hasPrefix("€") == true)
        gate.isOpen = true
        model.tryAgain()
        await eventually("the next lists") {
            model.unsoldCurrency == "USD" && model.soldCurrency == "USD"
        }
        #expect(model.unsoldRows.first?.cells[.value]?.text.hasPrefix("$") == true)
        #expect(model.soldRows.first?.cells[.proceeds]?.text.hasPrefix("$") == true)
    }

    /// The sales are not asked for before the summary says the year, so those of the group before
    /// stand complete beside the next one's holdings.
    @Test(arguments: ["/investments/tax", "/investments/tax/sales", "/investments/tax/unsold"])
    func listsOfTwoGroupsAreNotComplete(_ late: String) async throws {
        let gate = Gate()
        let (model, choices) = try await twoGroups(waits: { $0 == late }, gate: gate)
        choices.group = "brokerage"
        // At once, before anything is asked for again.
        #expect(!model.listsAreComplete)
        await eventually("the others") {
            [
                late == "/investments/tax" || model.currency == "USD",
                late.hasSuffix("unsold") || model.unsoldCurrency == "USD",
                late == "/investments/tax/unsold" ? model.soldCurrency == "USD" : true,
            ].allSatisfy(\.self)
        }
        #expect(!model.listsAreComplete)
        gate.isOpen = true
        model.tryAgain()
        await eventually("all of the next group") {
            model.listsAreComplete && model.soldCurrency == "USD"
        }
    }

    // MARK: What If I Sell

    @Test func aSaleIsInTheCurrencyOfTheHoldingsAccount() async throws {
        let session = try await household([Self.brokerage: "EUR"]) {
            $0.path == "/accounts/\(Self.index)"
        }
        let model = try #require(
            SellEstimateModel(
                scope: .all, account: Self.brokerage, symbol: "EXTM", session: session))
        model.start()
        await eventually("the estimate") { !model.tiles.isEmpty && model.currency == "EUR" }
        #expect(model.tiles[0].value == "€10,342.00")
        // The account of the next one is not read: not the euros of the one before, nor dollars.
        model.choose(try #require(model.holdings.first { $0.account == Self.index }))
        #expect(model.currency == Values.unknownCurrency)
    }

    // MARK: Pages

    /// The second page of a list is on its way: its totals are there, and its rows are not.
    @Test(arguments: ["/investments/tax/unsold", "/investments/tax/sales"])
    func aListIsCompleteWithItsLastPage(_ path: String) async throws {
        let backend = SyntheticBackend(rows: 60, scene: .investmentsTax)
        let whole = try #require(backend.handler(of: path))
        let isHere = Mutex(false)
        backend.answer(path) { request in
            let isSecond = request.query.contains { $0.name == "cursor" }
            if isSecond, !isHere.withLock({ $0 }) { throw SyntheticRefusal.unanswered(request) }
            let first = APIRequest.get(
                path,
                query: request.query.filter { $0.name != "cursor" }
                    .map { ($0.name, $0.value ?? "") })
            let answer = try whole(first).decode(JSONValue.self)
            return try .synthetic(isSecond ? answer : answer.with(["next_cursor": "2"]))
        }
        let session = AppSession(household: backend)
        session.start()
        await eventually("the session") { session.today != nil }
        let model = try await tax(session)
        await eventually("the second page was asked for") {
            (path.hasSuffix("sales") ? model.soldProblem : model.unsoldProblem) != nil
        }
        #expect(!model.listsAreComplete)
        isHere.withLock { $0 = true }
        model.tryAgain()
        await eventually("every page") { model.listsAreComplete }
    }

    /// The first page changed and says another one follows, while the second page is still the one
    /// that followed before.
    @Test func aPageThatNoLongerFollowsDoesNotCount() async throws {
        let path = "/investments/tax/sales"
        let backend = SyntheticBackend(rows: 60, scene: .investmentsTax)
        let whole = try #require(backend.handler(of: path))
        let next = Mutex("2")
        let answer = try whole(.get(path, query: [("year", "2026")])).decode(JSONValue.self)
        backend.answer(path) { request in
            let isFirst = !request.query.contains { $0.name == "cursor" }
            return try .synthetic(
                isFirst ? answer.with(["next_cursor": .string(next.withLock { $0 })]) : answer)
        }
        let session = AppSession(household: backend)
        session.start()
        await eventually("the session") { session.today != nil }
        let reads = try #require(session.reads)
        let list = PagedRead<Int, TaxSales> { $0.nextCursor }
        func read() {
            list.read(about: 1, from: reads) { cursor in
                .get(path, query: cursor.map { [("cursor", $0)] } ?? [])
            }
        }
        read()
        await eventually("the first page") { list.cursors == ["2"] }
        read()
        await eventually("the second page") { list.isComplete }
        next.withLock { $0 = "3" }
        reads.refresh(path)
        await eventually("the changed first page") { list.cursors == ["3", nil] }
        #expect(!list.isComplete)
        read()
        #expect(!list.isComplete)
        await eventually("the page that follows now") { list.isComplete }
    }
}
