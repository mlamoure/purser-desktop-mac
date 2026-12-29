import Foundation
import PurserAPI
import Testing

@testable import PurserKit

@MainActor @Suite struct AccountOptionTests {
    private let values = OptionSamples.values

    private func options(
        _ type: String, _ more: [String: JSONValue] = [:], isAdministrator: Bool = true
    ) throws -> [AccountOption] {
        let account = try OptionSamples.account(type, more)
        return AccountOption.allCases.filter {
            account.offers($0, isAdministrator: isAdministrator)
        }
    }

    // MARK: The menu

    @Test func theMenuFollowsTheType() throws {
        for type in ["checking", "savings", "cash"] {
            #expect(
                try options(type) == [
                    .reconcile, .rename, .type, .minimumBalance, .mergeSplitEntries, .addFavorite,
                    .hide, .close,
                ])
        }
        #expect(
            try options("credit_card") == [
                .reconcile, .rename, .creditLimit, .statementDay, .mergeSplitEntries, .addFavorite,
                .hide, .close,
            ])
        #expect(
            try options("brokerage", ["holdings_source": "manual"]) == [
                .reconcile, .rename, .kind, .holdings, .mergeSplitEntries, .addFavorite, .hide,
                .close,
            ])
        #expect(
            try options("loan") == [
                .rename, .securedBy, .mergeSplitEntries, .addFavorite, .hide, .close,
            ])
        #expect(
            try options("property") == [.rename, .mergeSplitEntries, .addFavorite, .hide, .close])
    }

    @Test func aBankFeedAddsItsOwn() throws {
        let fed: [String: JSONValue] = ["feed_provider": "simplefin"]
        #expect(try options("checking", fed).contains(.startingBalance))
        #expect(try options("credit_card", fed).contains(.startingBalance))
        #expect(try !options("brokerage", fed).contains(.startingBalance))
        #expect(try options("checking", fed).contains(.feed))
        // Those settings are an administrator's.
        #expect(try !options("checking", fed, isAdministrator: false).contains(.feed))
        #expect(try options("checking", fed, isAdministrator: false).contains(.startingBalance))
        // A connection alone is no feed.
        #expect(try !options("checking", ["connection_id": "c"]).contains(.feed))
    }

    /// The server reconciles a brokerage's cash only where its holdings are entered in Purser.
    @Test func cashIsReconciledWithHoldingsEnteredInPurserOnly() throws {
        for (source, isOffered) in [("manual", true), ("feed", false)] {
            let offered = try options(
                "brokerage", ["holdings_source": .string(source), "feed_provider": "simplefin"])
            #expect(offered.contains(.reconcile) == isOffered, "\(source)")
        }
    }

    // MARK: A starting balance

    /// Each answer has its own words: a second try after a lost answer finds it set already.
    @Test(arguments: [
        ("set", "Starting balance set: $912.90 on Sep 22, 2026."),
        ("unchanged", "The starting balance on Sep 22, 2026 is $912.90 already."),
        ("removed", "The starting balance was removed."),
        ("none", "No starting balance is needed."),
    ])
    func whatBecameOfAStartingBalance(_ status: String, _ words: String) async throws {
        let backend = StubBackend { request in
            let isPreview = request.json["dry_run"] == true
            return try .synthetic([
                "status": .string(isPreview ? "set" : status), "amount": "912.9000",
                "bank_balance": "14777.49", "bank_balance_date": "2026-12-26",
                "entry_date": "2026-09-22",
            ])
        }
        let start = StartingBalance(
            try OptionSamples.account("checking"), writer: OptionSamples.writer(backend))
        start.ask()
        await eventually("the preview") { start.canSave }
        #expect(try await start.save(values) == words)
    }

    @Test func aMemberSeesHoldingsFromAFeedOnly() throws {
        #expect(
            try options("brokerage", ["holdings_source": "feed"], isAdministrator: false)
                .contains(.holdings))
        #expect(
            try !options("brokerage", ["holdings_source": "manual"], isAdministrator: false)
                .contains(.holdings))
    }

    @Test func aClosedAccountIsOnlyReopened() throws {
        for type in ["checking", "savings", "cash", "credit_card", "brokerage", "loan", "property"]
        {
            let closed: [String: JSONValue] = [
                "closed_at": "2026-12-01T00:00:00Z", "feed_provider": "simplefin",
            ]
            #expect(try options(type, closed) == [.addFavorite, .reopen])
        }
    }

    @Test func aFavoriteIsRemovedAlsoWhenItIsClosed() throws {
        let favorite: [String: JSONValue] = ["favorite_at": "2026-12-01T00:00:00Z"]
        let open = try options("savings", favorite)
        #expect(open.contains(.removeFavorite) && !open.contains(.addFavorite))
        let closed = favorite.merging(["closed_at": "2026-12-01T00:00:00Z"]) { $1 }
        #expect(try options("savings", closed) == [.removeFavorite, .reopen])
    }

    @Test func aHiddenAccountIsUnhidden() throws {
        let hidden = try options("savings", ["hidden_at": "2026-12-01T00:00:00Z"])
        #expect(hidden.contains(.unhide) && !hidden.contains(.hide))
        #expect(hidden.contains(.close) && hidden.contains(.rename))
    }

    // MARK: What is sent

    @Test func onlyWhatChangedIsSent() throws {
        let account = try OptionSamples.account(
            "checking", ["min_balance": "500.0000", "description": "For the house"])
        var draft = AccountDraft(account)
        #expect(draft.changes.isEmpty)
        draft.name = " House "
        #expect(draft.changes == ["name": "House"])
        draft.name = account.name
        draft.minimumBalance = Money("500.00")
        #expect(draft.changes.isEmpty, "the same amount")
        draft.minimumBalance = Money("750.10")
        #expect(draft.changes == ["min_balance": "750.10"])
        draft.minimumBalance = nil
        draft.description = " "
        #expect(draft.changes == ["min_balance": .null, "description": ""])
    }

    @Test func aKindFillsItsGroupAndTaxType() throws {
        let account = try OptionSamples.account(
            "brokerage",
            [
                "investment_kind": "brokerage", "investment_group": "brokerage",
                "tax_treatment": "taxable", "holdings_source": "manual",
            ])
        var draft = AccountDraft(account)
        draft.choose(kind: "roth_ira")
        // The server fills the two.
        #expect(draft.changes == ["investment_kind": "roth_ira"])
        draft.taxType = "taxable"
        #expect(draft.changes == ["investment_kind": "roth_ira", "tax_treatment": "taxable"])
        draft.choose(kind: "brokerage")
        #expect(draft.changes.isEmpty)
        draft.lotMethod = "lifo"
        #expect(draft.changes == ["lot_method": "lifo"])
    }

    @Test func aStatementDayIsADayOfTheMonth() throws {
        var draft = AccountDraft(try OptionSamples.account("credit_card"))
        for text in ["0", "32", "1.5", "x", "-1", "١"] {
            draft.statementDay = text
            #expect(draft.problem(testValues)?.message == "Enter a day from 1 to 31.", "\(text)")
        }
        draft.statementDay = " 31 "
        #expect(draft.problem(testValues) == nil && draft.changes == ["statement_close_day": 31])
        draft.statementDay = ""
        #expect(draft.problem(testValues) == nil && draft.changes.isEmpty)
    }

    @Test func aCreditLimitIsPositive() throws {
        var draft = AccountDraft(try OptionSamples.account("credit_card"))
        for text in ["0", "-5.00"] {
            draft.creditLimit = Money(text)
            #expect(
                draft.problem(testValues)?.message == "Enter a positive amount such as 10000.00.")
            #expect(
                draft.problem(PurserKitTests.values("de_DE"))?.message
                    == "Enter a positive amount such as 10000,00.")
        }
        draft.creditLimit = Money("6000.00")
        #expect(draft.problem(testValues) == nil && draft.changes == ["credit_limit": "6000.00"])
    }

    // MARK: Questions

    @Test func changingTheSourceOfHoldingsAsksFirst() throws {
        let account = try OptionSamples.account(
            "brokerage",
            ["feed_provider": "simplefin", "holdings_source": "feed", "balance_true_up": true])
        var draft = AccountDraft(account)
        #expect(draft.question(values) == nil)
        draft.keepsCashInStep = false
        #expect(draft.question(values) == nil, "nothing to ask")
        draft.holdingsSource = "manual"
        #expect(draft.question(values)?.action == "Enter Holdings in Purser")
        #expect(draft.changes == ["holdings_source": "manual"], "the other setting is not shown")

        var back = AccountDraft(
            try OptionSamples.account("brokerage", ["holdings_source": "manual"]))
        back.holdingsSource = "feed"
        #expect(back.question(values)?.action == "Take Holdings from SimpleFIN")
    }

    @Test func flippingTheSignAsksFirst() throws {
        var draft = AccountDraft(
            try OptionSamples.account("checking", ["feed_provider": "simplefin"]))
        draft.feedStart = LedgerDay("2026-06-01")
        draft.driftBasis = "posted_only"
        #expect(draft.question(values) == nil)
        draft.flipsSign = true
        #expect(draft.question(values)?.action == "Flip the Sign")
        #expect(
            draft.changes == [
                "feed_invert": true, "feed_start": "2026-06-01",
                "drift_basis_override": "posted_only",
            ])
        var back = AccountDraft(try OptionSamples.account("checking", ["feed_invert": true]))
        back.flipsSign = false
        #expect(back.question(values)?.action == "Stop Flipping the Sign")
    }

    // MARK: Closing

    private func category(_ path: String) throws -> Components.Schemas.AccountOut {
        let all = try Coding.decoder.decode(
            [Components.Schemas.AccountOut].self, from: SyntheticBackend.fixture("categories"))
        return try #require(all.first { $0.path == path }, "no category \(path)")
    }

    @Test func closingSaysWhatItPosts() throws {
        func words(_ type: String, _ balance: String) throws -> String? {
            ClosingAccount(
                try OptionSamples.account(type, ["balance": .string(balance)]), categories: []
            ).consequence(values)
        }
        #expect(
            try words("checking", "125.5000")
                == "Purser will post a final balancing transaction of -$125.50 to this category.")
        #expect(
            try words("credit_card", "-18.25")
                == "Purser will post a final balancing transaction of $18.25 to this category.")
        #expect(try words("savings", "0.0000") == nil)
        #expect(try words("loan", "-1000.00")?.contains("change in its balance") == true)
        #expect(try words("property", "1000.00")?.contains("Sell or Dispose…") == true)
    }

    @Test func aBalanceNeedsACategoryUnlessItIsAValue() throws {
        func needs(_ type: String, _ more: [String: JSONValue]) throws -> Bool {
            ClosingAccount(try OptionSamples.account(type, more), categories: []).needsCategory
        }
        #expect(try needs("checking", [:]))
        #expect(try !needs("checking", ["balance": "0"]))
        #expect(try !needs("loan", [:]) && !needs("property", [:]))
        // A brokerage's cash is what counts, not its holdings.
        #expect(try !needs("brokerage", ["postings_balance": "0"]))
        #expect(try needs("brokerage", ["postings_balance": "12.00", "balance": "0"]))
    }

    @Test func theCategoryIsOneWithoutOthersBeneathIt() throws {
        let closing = ClosingAccount(
            try OptionSamples.account("checking"),
            categories: [
                try category("expenses.food"), try category("expenses.food.groceries"),
                try category("income.salary"),
            ])
        let paths = closing.categories.choices.map(\.value)
        #expect(paths.contains("expenses.food.groceries") && paths.contains("income.salary"))
        #expect(!paths.contains("expenses.food"))
        #expect(closing.makesUsualCategory)
    }

    // MARK: Cash

    @Test func aBrokeragesCashIsReconciledToAStatement() async throws {
        var cash = CashReconcile(day: OptionSamples.today)
        cash.balance = Money("25.10")
        cash.includesPending = true
        cash.note = " From the paper "
        #expect(
            cash.body(dryRun: true) == [
                "as_of": "2026-12-26", "statement_balance": "25.10", "component": "cash",
                "basis": "pending_inclusive", "dry_run": true, "note": "From the paper",
            ])
        func answer(_ adjustment: String, rows: JSONValue = .null) throws -> CashReconcile.Answer {
            try JSONValue.object([
                "as_of": "2026-12-26", "statement_balance": "25.10", "ledger_balance": "5.00",
                "adjustment": .string(adjustment), "rows_cleared": rows,
            ]).decode(CashReconcile.Answer.self)
        }
        let names = PathNames([Components.Schemas.AccountOut]())
        #expect(
            try answer("0").preview(values, currency: "USD", names: names)
                == "The register already matches $25.10 on Dec 26, 2026; nothing would be posted.")
        #expect(
            try answer("20.10", rows: 1).preview(values, currency: "USD", names: names)
                == "The register shows $5.00 on Dec 26, 2026. Reconciling posts an adjustment of "
                + "+$20.10 to Reconciliation adjustments. 1 row would be marked cleared.")
        #expect(
            try answer("0", rows: 2).result(values, currency: "USD")
                == "Reconciled: the register already matched the statement. 2 rows marked cleared.")
        #expect(
            try answer("-20.10", rows: 0).result(values, currency: "USD")
                == "Reconciled: an adjustment of -$20.10 on Dec 26, 2026.")
    }
}
