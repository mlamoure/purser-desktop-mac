import Foundation
import Testing

@testable import PurserKit

@Suite struct AccountMappingTests {
    private let values = Values.sample

    private func mapping(_ text: String, accounts: String = "[]") throws -> AccountMapping {
        let details = try json(text)
        return AccountMapping(
            details, external: details.text("external_id") ?? "ext",
            accounts: try json(accounts).elements)
    }

    @Test func itStartsFromTheServersProposal() throws {
        let map = try mapping(
            """
            {"external_id": "ext-1", "name": "Rewards Card", "currency": "USD", "proposal":
              {"action": "map", "name": "Rewards Card", "type": "credit_card",
               "path": "liabilities.rewards_card", "starting_balance": true,
               "type_basis": "balance", "confident": true}}
            """)
        #expect(map.name == "Rewards Card" && map.type == "credit_card")
        #expect(map.path == "liabilities.rewards_card" && map.startsFromBalance)
        #expect(
            map.typeNote?.hasPrefix("Proposed because the account owes money") == true)
        var other = map
        other.type = "checking"
        #expect(other.typeNote == nil, "the reason holds only for the proposed type")
        #expect(other.path == "assets.rewards_card")
    }

    @Test func withoutAProposalTheBanksNameDecides() throws {
        let map = try mapping(#"{"external_id": "ext-2", "name": "Discover Online Savings"}"#)
        #expect(map.type == "savings" && map.path == "assets.discover_online_savings")
        #expect(map.typeNote == nil)
        for (name, type) in [
            ("Example Auto Loan", "loan"), ("Example 401(k)", "brokerage"),
            ("Example Visa", "credit_card"), ("Example Everyday", "checking"),
        ] {
            #expect(AccountMapping.guessType(name) == type)
        }
        #expect(
            AccountMapping.path(type: "credit_card", name: "", external: "Card-9")
                == "liabilities.card_9")
    }

    @Test func aLikelyDuplicateSaysSo() throws {
        let map = try mapping(
            """
            {"external_id": "ext-3", "name": "Checking", "proposal": {"action": "ignore",
              "duplicate_of": "Everyday Checking", "name": "Checking", "type": "checking",
              "path": "assets.checking", "starting_balance": true, "type_basis": "name"}}
            """)
        #expect(
            map.duplicateNote
                == "This looks like an account another bank login already delivers (Everyday "
                + "Checking). If it is the same account, ignore it instead of mapping it.")
        let unnamed = try mapping(
            #"{"proposal": {"action": "ignore", "duplicate_of": "fa_123"}}"#)
        #expect(
            unnamed.duplicateNote?.hasPrefix(
                "This looks like an account another bank login already delivers. If") == true)
    }

    @Test func anExistingAccountImportsFromTheProposedDayAndStartsOnlyWhereItCan() throws {
        let accounts = """
            [{"id": "a1", "name": "Everyday", "path": "assets.everyday", "type": "checking",
              "currency": "USD", "proposed_feed_start": "2026-12-12"},
             {"id": "a2", "name": "House", "path": "assets.house", "type": "property",
              "currency": "USD"},
             {"id": "a3", "name": "Euro", "path": "assets.euro", "type": "checking",
              "currency": "EUR"},
             {"id": "a4", "name": "Card", "type": "credit_card", "currency": "USD",
              "external_id": "x"},
             {"id": "a5", "name": "Old", "type": "checking", "currency": "USD",
              "closed_at": "2026-01-01T00:00:00Z"}]
            """
        var map = try mapping(#"{"external_id": "ext", "name": "Card"}"#, accounts: accounts)
        #expect(
            map.existing.map { $0.words(values) } == [
                "Everyday · imports from Dec 12, 2026", "House",
                "Card (replaces its current feed)",
            ])
        map.isNew = false
        #expect(!map.startsFromBalance && !map.isReady)
        map.startsFromBalance = true
        map.account = "a1"
        #expect(
            map.body == [
                "external_id": "ext", "account_id": "a1", "starting_balance": true,
                "feed_start": "2026-12-12",
            ])
        map.account = "a2"
        #expect(
            map.body == ["external_id": "ext", "account_id": "a2", "starting_balance": false])
        map.isNew = true
        map.type = "credit_card"
        #expect(
            map.body == [
                "external_id": "ext", "starting_balance": true,
                "create": [
                    "name": "Card", "path": "liabilities.card", "type": "credit_card",
                    "currency": "USD",
                ],
            ])
    }

    @Test func aTypedPathStays() throws {
        var map = try mapping(#"{"external_id": "ext", "name": "Everyday"}"#)
        map.name = "Joint"
        #expect(map.path == "assets.joint")
        map.type(path: "assets.bank.joint")
        map.name = "Shared"
        #expect(map.path == "assets.bank.joint" && map.isReady)
        map.type(path: " ")
        #expect(!map.isReady)
    }
}
