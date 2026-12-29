import Foundation
import Testing

@testable import PurserKit

@Suite struct GoToRankingTests {
    private func rank(_ name: String, _ typed: String) -> Int? {
        GoToRanking.rank(name, for: typed)
    }

    @Test func aNameIsFoundFromItsBeginningFirst() throws {
        let ranks = [
            rank("Savings", "savings"), rank("Savings Plus", "savings"),
            rank("Old Savings", "savings"), rank("Everyday Checking", "ch ev"),
            rank("Everyday Checking", "heck"),
        ]
        #expect(ranks == [0, 1, 2, 3, 4])
        #expect(rank("Everyday Checking", "card") == nil && rank("Savings", " ") == nil)
    }

    @Test func caseAccentsAndPunctuationDoNotCount() {
        #expect(rank("Bills & income", "bills income") == 0)
        #expect(rank("Café Contoso", "cafe") == 1)
        #expect(rank("BRK.B", "brkb") == 0)
    }

    @Test func equalPlacesKeepTheirOrder() {
        let places = ["Harbor Card", "Harbor Checking", "My Harbor"].map {
            GoToPlace(.account, $0, nil, .account($0, transaction: nil))
        }
        #expect(
            GoToRanking.best(of: places.reversed(), for: "harbor").map(\.name)
                == ["Harbor Checking", "Harbor Card", "My Harbor"])
    }
}

/// Go To… over the synthetic household, without a view.
@MainActor @Suite(.serialized) struct GoToModelTests {
    private let session: AppSession

    init() async throws {
        session = AppSession(household: await Self.household.value)
        session.start()
        await eventually("the session") { session.today != nil && !session.accounts.isEmpty }
    }

    private static let household = Task.detached { SyntheticBackend(rows: 500) }

    private func open(_ recent: [Route] = []) async throws -> GoToModel {
        let model = try #require(GoToModel(session: session, recent: recent))
        model.start()
        return model
    }

    private func account(_ name: String) throws -> Route {
        .account(try #require(session.accounts.first { $0.name == name }?.id), transaction: nil)
    }

    @Test func itOpensOnRecentPlaces() async throws {
        let savings = try account("Savings")
        let model = try await open([savings, .budgets, savings, .overview])
        #expect(model.places.map(\.name) == ["Savings", "Budgets", "Overview"])
        #expect(model.chosenPlace?.route == savings)
        model.move(1)
        #expect(model.chosenPlace?.route == .budgets)
        for _ in 0..<9 { model.move(1) }
        #expect(model.chosenPlace?.route == .overview, "it stops at the end")
        // A window that was nowhere else yet lists the pages.
        #expect(try await open().places.map(\.route) == Route.pages)
    }

    @Test func eachKindIsFoundByItsName() async throws {
        let model = try await open()
        for (typed, kind, spoken) in [
            ("everyday", GoToPlace.Kind.account, "Everyday Checking, Account"),
            ("budg", .page, "Budgets, Page"), ("exin", .holding, "EXIN, Holding, Index Brokerage"),
            ("contoso", .payee, "Contoso Coffee, Payee"),
        ] {
            model.text = typed
            await eventually("\(typed)") { model.places.contains { $0.spoken == spoken } }
            #expect(model.places.first { $0.spoken == spoken }?.kind == kind)
        }
        let payee = try #require(model.places.first { $0.kind == .payee })
        #expect(
            payee.route == .transactionsMatching(TransactionFilters(payee: "Contoso Coffee")))
    }

    @Test func nothingFoundOffersTheSearch() async throws {
        let model = try await open()
        model.text = "zebra"
        #expect(model.places.isEmpty, "the server may still know a payee")
        await eventually("the offer") { model.places.map(\.kind) == [.search] }
        #expect(model.chosenPlace?.spoken == "Search every account for “zebra”")
        #expect(
            model.chosenPlace?.route
                == .transactionsMatching(
                    TransactionFilters(rows: RegisterFilters(search: "zebra"))))
    }

    /// Payees come after the names this app has already.
    @Test func theBestIsChosenAlsoWhenItComesLater() async throws {
        let model = try await open()
        model.text = "co"
        let first = try #require(model.chosenPlace)
        #expect(first.kind != .payee && model.places.count > 1)
        await eventually("the payees") { model.places.first?.kind == .payee }
        #expect(model.chosenPlace == model.places.first)
        // Unless the person has moved in the meantime.
        model.text = ""
        model.text = "co"
        model.move(1)
        let moved = try #require(model.chosenPlace)
        await eventually("the payees") { model.places.first?.kind == .payee }
        #expect(model.chosenPlace == moved)
    }

    @Test func anEarlierTextsPayeesNeverAppear() async throws {
        let model = try await open()
        model.text = "contoso"
        model.text = "fabrikam"
        await eventually("the later text's") { model.places.contains { $0.kind == .payee } }
        #expect(model.places.allSatisfy { $0.name.lowercased().contains("fabrikam") })
    }
}
