import Foundation
import Testing

@testable import PurserKit

@Suite struct RuleTests {
    private let values = Values.sample
    private let dollars: Currencies = {
        var currencies = Currencies()
        currencies.add("USD", for: ["a", "b"])
        return currencies
    }()

    private func words(_ predicate: String, _ action: String, name: String = "Food") -> String {
        RuleSentence(name: { _ in name }, currencies: dollars, values: values).words(
            predicate, action)
    }

    @Test func aRuleThatLinksNothingDoesNotAsk() {
        #expect(LinkConfirmation(count: 0, activates: true).question == nil)
        #expect(
            LinkConfirmation(count: 1, activates: true).question
                == "Activating this rule links 1 pair now, as soon as you confirm (also any your "
                + "matching option would leave as cards). Linking transactions changes no "
                + "balance, so the balance check cannot catch a wrong one; unlink one from the rule's list."
        )
        let edit = LinkConfirmation(count: 3, activates: false)
        #expect(edit.question?.hasPrefix("This change links 3 more pairs now") == true)
        #expect(edit.button == "Link 3 pairs and Save")
    }

    @Test func quotedTextAndUnknownClausesSurvive() {
        #expect(
            words(#"description contains "A AND B" AND debit AND new clause"#, "-> expenses.food")
                == "bank text contains \"A AND B\", money out, new clause → category Food")
        let deleted = RuleSentence(
            name: { $0.uppercased() }, currencies: dollars, values: values
        )
        .words(#"payee contains "Example Hobby""#, "-> a deleted category")
        #expect(deleted == "payee contains \"Example Hobby\" → a deleted category")
    }

    @Test(arguments: [
        (
            "account in a.x AND payee prefix \"Ex\" AND credit",
            "on Food, payee starts with \"Ex\", money in"
        ),
        (
            "payee_or_description equals \"Ex\" AND account in a.x, a.y, a.z",
            "payee or bank text is \"Ex\" on Food, Food or Food"
        ),
        ("amount >= 1200.00", "amount is at least $1,200.00"), ("every row", "every transaction"),
        ("on or after 2026-12-01", "from Dec 1, 2026"),
        ("a leg's payee is \"Ex\" or an alias", "one side's payee is \"Ex\" (or an alias)"),
        ("legs <= 0 days apart", "both sides on the same day"),
        ("legs <= 1 days apart", "sides within 1 day"),
    ])
    func everyClauseTheWebKnows(_ predicate: String, _ expected: String) {
        #expect(
            RuleSentence(name: { _ in "Food" }, currencies: dollars, values: values)
                .when(predicate) == expected)
    }

    @Test func aRulesAmountIsInItsAccountsCurrency() throws {
        var currencies = Currencies()
        currencies.add("EUR", for: ["a", "assets.berlin"])
        currencies.add("EUR", for: ["b", "assets.paris"])
        currencies.add("USD", for: ["c", "assets.checking"])
        let sentence = RuleSentence(name: { $0 }, currencies: currencies, values: values)
        #expect(
            sentence.when("amount >= 12.00 AND account in assets.berlin, assets.paris")
                == "amount is at least €12.00 on assets.berlin or assets.paris")
        #expect(
            sentence.when("account in assets.checking AND amount = 5.00")
                == "on assets.checking, amount is $5.00")
        // Nobody can tell which of the two currencies it is in.
        #expect(sentence.when("amount = 5.00") == "amount is 5.00")
        #expect(
            sentence.when("amount = 5.00 AND account in assets.berlin, assets.checking")
                == "amount is 5.00 on assets.berlin or assets.checking")

        func transfer(_ one: String, _ other: String) throws -> Rule {
            try #require(
                Rule(
                    [
                        "id": "r1", "type": "transfer_link", "state": "active",
                        "pair_account_a": .string(one), "pair_account_b": .string(other),
                        "sentence": "links transfers of exactly 45.0000, up to 3 days apart",
                    ], name: { $0 }, currencies: currencies, values: values))
        }
        #expect(
            try transfer("a", "b").sentence
                == "Links transfers of exactly €45.00, up to 3 days apart")
        #expect(try transfer("a", "b").currency == "EUR")
        #expect(try transfer("a", "c").sentence.contains("exactly 45.00,"))
        let accounts = [("a", "EUR"), ("b", "EUR"), ("c", "USD")].map {
            RulesModel.Account(id: $0, name: $0, currency: $1)
        }
        #expect(TransferRuleForm(try transfer("a", "b")).currency(accounts) == "EUR")
    }

    @Test func whatARuleDoes() {
        #expect(
            words("debit", "-> payee \"Example\"") == "money out → rename the payee to \"Example\"")
        #expect(
            words("debit", "-> [assets.x]", name: "Savings") == "money out → transfer to Savings")
        #expect(
            words("debit", "link a.x <-> a.y", name: "X")
                == "money out → link transfers between X and X")
    }

    @Test func aConfirmationNeedsTheServersExactCount() {
        #expect(
            LinkConfirmation.count(
                in: "would link 12 historical pairs. Pass confirm_links=12 to proceed") == 12)
        #expect(
            LinkConfirmation.count(in: "would link 9 pairs. Pass confirm_links=12 to proceed")
                == nil)
        #expect(LinkConfirmation.count(in: "Unauthorized") == nil)
    }

    private func rule(_ text: String) throws -> Rule {
        try #require(Rule(try json(text), name: { $0 }, currencies: dollars, values: values))
    }

    @Test func howOftenItActed() throws {
        let filed = try rule(
            """
            {"id": "r1", "type": "categorize", "state": "active", "applied_count": 3,
             "last_applied_at": "2026-12-19T06:30:00Z", "predicate": "debit", "action": "-> x"}
            """)
        #expect(filed.appliedWords(values) == "Applied 3 times · last on Dec 19, 2026")
        #expect(filed.sentence == "Money out → category x" && filed.stored == "debit -> x")
        #expect(filed.actions == [.pause, .delete])
        let linked = try rule(
            #"{"id": "r2", "type": "transfer_link", "state": "draft", "applied_count": 1}"#)
        #expect(linked.appliedWords(values) == "Linked 1 time")
        #expect(linked.actions == [.activate, .edit, .links, .delete])
        let deleted = try rule(#"{"id": "r3", "type": "rename", "state": "archived"}"#)
        #expect(deleted.actions.isEmpty)
    }

    @Test func aTransferRulesFormSendsWhatDecidesAMatch() throws {
        var form = TransferRuleForm(
            try rule(
                """
                {"id": "r1", "type": "transfer_link", "state": "active", "pair_account_a": "a",
                 "pair_account_b": "b", "payee_scope_id": "p", "payee_scope": "Example",
                 "amount_exact": "50.0000", "own_window_days": null}
                """))
        #expect(form.who == .payee && form.payee == "Example" && form.problem == nil)
        form.days = "15"
        #expect(form.problem?.field == "days")
        form.days = "3"
        form.who = .prefix
        #expect(form.problem?.field == "prefix")
        form.prefix = "Online "
        form.amount = nil
        #expect(
            form.request(confirming: 2)
                == .json(
                    "PATCH", "/rules/r1",
                    [
                        "pair_account_a": "a", "pair_account_b": "b", "payee_scope_id": .null,
                        "match_field": "payee", "match_mode": "prefix", "match_text": "Online",
                        "amount_exact": .null, "window_days": 3, "effective_from": .null,
                        "confirm_links": 2,
                    ]))
    }

    @Test func aLinkIsTakenApartWhereItWasMade() throws {
        let split = RuleLink(
            try json(#"{"kind": "split", "merge_id": "m1", "transaction_id": "t1"}"#))
        #expect(split.button == "Undo Match" && split.undoing.path == "/merges/m1")
        let pair = RuleLink(try json(#"{"kind": "merge", "transaction_id": "t1"}"#))
        #expect(pair.button == "Unlink" && pair.undoing.path == "/transactions/t1/unlink-transfer")
    }
}
