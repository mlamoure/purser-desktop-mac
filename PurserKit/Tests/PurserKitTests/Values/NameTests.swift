import Foundation
import PurserAPI
import Testing

@testable import PurserKit

@Suite struct NameTests {
    /// Accounts as the server lists them, from the synthetic household's own.
    private func accounts(_ names: [(String, String)], closed: Set<String> = []) throws
        -> [Components.Schemas.AccountOut]
    {
        let one = try #require(
            try Coding.decoder.decode(
                [Components.Schemas.AccountOut].self, from: SyntheticBackend.fixture("accounts")
            ).first)
        return names.map { path, name in
            var account = one
            (account.id, account.path, account.name) = (path, path, name)
            account.isVirtual = false
            account.closedAt = closed.contains(path) ? .now : nil
            return account
        }
    }

    private func list(_ offer: CategoryList.Offer = .init()) throws -> CategoryList {
        CategoryList(
            categories: try accounts([
                ("expenses", "Expenses"), ("expenses.dining", "Dining"),
                ("expenses.dining.coffee", "Coffee"), ("expenses.food", "Food & drink"),
                ("expenses.food.coffee", "Coffee"), ("expenses.food.groceries", "Groceries"),
                ("expenses.rent", "Rent"),
            ]),
            accounts: try accounts(
                [
                    ("assets.checking", "Everyday Checking"), ("assets.savings", "Savings"),
                    ("assets.old", "Old"),
                ], closed: ["assets.old"]),
            account: "assets.checking", offer: offer)
    }

    @Test func paths() {
        let names = PathNames([
            (path: "expenses.dining", name: "Dining"),
            (path: "expenses.dining.coffee", name: "Coffee"),
        ])
        #expect(names.name("expenses.dining.coffee") == "Coffee")
        #expect(names.name("equity.securities") == "Securities")
        #expect(names.name("expenses.dining.coffee_shops") == "Coffee shops")
        #expect(names.name("") == "—")
        #expect(names.withParents("expenses.dining.coffee") == "Dining › Coffee")
        #expect(names.withParents("expenses.dining") == "Dining")
        #expect(names.withParents("expenses.travel.air_fare") == "Travel › Air fare")
    }

    @Test func categoryCells() {
        let names = PathNames([(path: "assets.savings", name: "Savings")])
        #expect(names.category("[assets.savings]") == "Transfer to Savings")
        #expect(names.category("[assets.savings]", moneyIn: true) == "Transfer from Savings")
        #expect(names.category(CategoryChoice.securitiesTrade) == "Securities trade")
        #expect(names.category("expenses.rent") == "Rent")
        #expect(names.category(nil) == "—")
    }

    @Test func theListIsAHierarchyThenTransfers() throws {
        let choices = try list(.init(moneyIn: true, securitiesTrade: true)).choices
        #expect(
            choices.map { String(repeating: "  ", count: $0.depth) + $0.name } == [
                "Expenses", "  Dining", "    Coffee", "  Food & drink", "    Coffee",
                "    Groceries", "  Rent", "Securities trade", "Transfer from Savings",
            ])
        #expect(try list(.init(transfers: false)).choices.last?.name == "Rent")
        #expect(choices.last?.value == "[assets.savings]")
    }

    @Test func twoOfOneNameAreToldApart() throws {
        let labels = try list().choices.map(\.label)
        #expect(labels.contains("Coffee (Dining)") && labels.contains("Coffee (Food & drink)"))
        #expect(labels.contains("Groceries"))
    }

    @Test func typingCompletes() throws {
        let list = try list()
        #expect(list.completion(of: "gro")?.text == "Groceries")
        #expect(list.completion(of: "cof")?.text == "Coffee (Dining)")
        #expect(list.completion(of: "Food & drink › c")?.choice.value == "expenses.food.coffee")
        #expect(list.completion(of: "transfer to s")?.choice.value == "[assets.savings]")
        #expect(list.completion(of: "xyz") == nil)
        #expect(list.completion(of: "") == nil)
    }

    @Test func aFinishedTextIsOneChoiceOrNone() throws {
        let list = try list()
        #expect(list.choice(named: "groceries ")?.value == "expenses.food.groceries")
        #expect(list.choice(named: "Food & drink › Coffee")?.value == "expenses.food.coffee")
        #expect(list.choice(named: "Coffee") == nil)
        #expect(list.choice(named: "Groc") == nil)
        #expect(list.choice(named: "") == nil)
    }

    @Test func aValueThatIsNotOfferedKeepsItsName() throws {
        let list = try list()
        #expect(list.choice(for: "[assets.old]").label == "Transfer to Old")
        #expect(list.choice(for: "expenses.pet_care").label == "Pet care")
    }
}

@Suite struct AccountFilterTests {
    private let accounts = [
        AccountFilter.Account(id: "chk", name: "Checking", type: "checking"),
        AccountFilter.Account(id: "sav", name: "Savings", type: "savings"),
        AccountFilter.Account(id: "card", name: "Example Card", type: "credit_card"),
        AccountFilter.Account(id: "home", name: "Home", type: "property"),
        AccountFilter.Account(id: "mort", name: "Mortgage", type: "loan"),
    ]

    private func words(_ filter: AccountFilter) -> [String] {
        filter.tokens.map { filter.words($0, accounts: accounts, values: values()) }
    }

    private func query(_ filter: AccountFilter) -> [String] {
        filter.query.map { "\($0.0)=\($0.1)" }
    }

    @Test func allButSome() {
        var filter = AccountFilter()
        #expect(filter.isEmpty && filter.query.isEmpty)
        filter.set(.accounts, "mort", on: false)
        filter.set(.accounts, "home", on: false)
        filter.set(.accounts, "home", on: false)
        #expect(!filter.isOn(.accounts, "mort") && filter.isOn(.accounts, "chk"))
        #expect(query(filter) == ["exclude_accounts=mort", "exclude_accounts=home"])
        #expect(words(filter) == ["Without Mortgage", "Without Home"])
        filter.remove(.without(.accounts, "mort"))
        #expect(words(filter) == ["Without Home"])
        #expect(accounts.filter(filter.counts).count == 4)
    }

    @Test func switchingKeepsWhatIsTicked() {
        var filter = AccountFilter()
        filter.set(.accounts, "mort", on: false)
        filter.setMode(.accounts, .onlyThese, all: accounts.map(\.id))
        #expect(filter.isOn(.accounts, "chk") && !filter.isOn(.accounts, "mort"))
        #expect(words(filter) == ["Only 4 accounts"])
        filter.set(.accounts, "home", on: false)
        filter.set(.accounts, "card", on: false)
        #expect(words(filter) == ["Only Checking and Savings"])
        filter.setMode(.accounts, .allExcept, all: accounts.map(\.id))
        #expect(accounts.filter(filter.counts).map(\.id) == ["chk", "sav"])
    }

    @Test func onlyNoneCountsNothingAndSendsABlank() {
        var filter = AccountFilter()
        filter.setMode(.accounts, .onlyThese, all: [])
        #expect(query(filter) == ["include_accounts="])
        #expect(words(filter) == ["No accounts"])
        #expect(!accounts.contains(where: filter.counts))
        filter.remove(.only(.accounts))
        #expect(filter.isEmpty)
    }

    @Test func types() {
        var filter = AccountFilter()
        filter.set(.types, "loan", on: false)
        #expect(words(filter) == ["Without loan accounts"])
        #expect(query(filter) == ["exclude_account_types=loan"])
        filter.setMode(.types, .onlyThese, all: ["checking", "credit_card"])
        #expect(words(filter) == ["Only checking and credit card accounts"])
    }

    @Test func aQueryReadsBack() {
        let filter = AccountFilter(query: [
            ("include_accounts", "chk"), ("include_accounts", "sav"), ("exclude_accounts", "sav"),
            ("start", "2026-12-01"),
        ])
        #expect(query(filter) == ["include_accounts=chk"])
        #expect(AccountFilter(query: filter.query) == filter)
        let none = AccountFilter(query: [("include_account_types", "")])
        #expect(query(none) == ["include_account_types="])
    }

    @Test func theServersAccounts() throws {
        var read = try Coding.decoder.decode(
            [Components.Schemas.AccountOut].self, from: SyntheticBackend.fixture("accounts"))
        read[0].isVirtual = true
        read[1].closedAt = .now
        let list = AccountFilter.Account.list(read)
        #expect(list.count == read.count - 1)
        #expect(list[0].label == "\(read[1].name) (closed)")
    }
}
