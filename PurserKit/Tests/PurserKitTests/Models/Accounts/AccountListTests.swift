import Foundation
import PurserAPI
import Testing

@testable import PurserKit

/// The Accounts list, case by case as the Linux client's `accounts.rs` and the web's own tests.
@Suite struct AccountListTests {
    let values = Samples.values

    private func headings(_ lines: [AccountLine]) -> [String] {
        lines.filter(\.isHeading).map { $0.spokenHeading(values) }
    }

    @Test func accountsGoIntoTheSidebarsGroupsWithExactSubtotals() {
        let lines = AccountLine.list(Samples.mixed)
        #expect(
            headings(lines)
                == [
                    "Banking, 2 accounts, $2,000.75", "Credit cards, 1 account, -$99.99",
                    "Investments, 1 account, $5,000.00", "Property, 1 account, $18,000.00",
                    "Loans, 1 account, -$250,000.00", "Other, 1 account, $1.00",
                ].map { $0.replacing("-$", with: spokenMinus) })
        #expect(lines[0].lines.map(\.name) == ["Checking", "Savings"])
        #expect(lines.allSatisfy { !$0.lines.contains(where: \.isHeading) })
        #expect(AccountLine.list([]).isEmpty)
    }

    /// How a negative amount is spoken is `Values`' to say.
    private var spokenMinus: String {
        let spoken = values.spokenMoney(Money("-1.00"), currency: "USD")
        return String(spoken.prefix(while: { !$0.isNumber }))
    }

    @Test func aRowReadsAsOneSentence() {
        let card = Samples.account("a", "Rewards Card", "credit_card", "380.0000")
        #expect(
            card.spoken(values, lastSynced: nil, now: Samples.now)
                == "Rewards Card, Credit card, $380.00, Entered by hand")
        let fed = Samples.account(
            "b", "Savings", "savings", "1.5", favorite: true, connection: "c",
            provider: "simplefin", hidden: true, closed: true)
        #expect(
            fed.spoken(values, lastSynced: .never, now: Samples.now)
                == "Favorite, Savings, Savings account, hidden, closed, $1.50, "
                + "synced through SimpleFIN, not synced yet")
        let recent = LastSynced.at(Samples.now.addingTimeInterval(-300))
        #expect(
            fed.spoken(values, lastSynced: recent, now: Samples.now)
                .hasSuffix("5 minutes ago"))
        let unknown = Samples.account("c", "New", "cash", nil)
        #expect(
            unknown.spoken(values, lastSynced: nil, now: Samples.now)
                == "New, Cash account, balance not known, Entered by hand")
    }

    @Test(arguments: [
        ("checking", nil, "Checking account"), ("brokerage", nil, "Brokerage account"),
        ("credit_card", nil, "Credit card"), ("loan", nil, "Loan"),
        ("property", "car", "Car"), ("property", "art", "Art & collectibles"),
        ("property", nil, "Other"), ("property", "spaceship", "Other"),
        ("crypto_wallet", nil, "Crypto wallet"),
    ])
    func aTypeInWords(_ type: String, _ kind: String?, _ words: String) {
        #expect(values.accountTypeName(type, assetKind: kind) == words)
    }

    @Test func investmentAccountsAreUnderTheirPartsWhenThereAreSeveral() {
        let lines = AccountLine.list([
            Samples.account("i-1", "Example IRA", "brokerage", "2000", group: "retirement"),
            Samples.account("i-2", "Example Brokerage", "brokerage", "500"),
            Samples.account("i-3", "Example HSA", "brokerage", "0.10", group: "other"),
        ])
        #expect(headings(lines) == ["Investments, 3 accounts, $2,500.10"])
        #expect(
            headings(lines[0].lines) == [
                "Brokerage, 1 account, $500.00", "Retirement, 1 account, $2,000.00",
                "Other, 1 account, $0.10",
            ])
        #expect(lines[0].lines.flatMap(\.lines).map(\.id) == ["i-2", "i-1", "i-3"])

        let one = AccountLine.list([
            Samples.account("i-1", "A", "brokerage", "1", group: "retirement"),
            Samples.account("i-2", "B", "brokerage", "2", group: "retirement"),
        ])
        #expect(one[0].lines.map(\.id) == ["i-1", "i-2"])
    }

    @Test func mixedCurrenciesAreNotAdded() {
        let lines = AccountLine.list([
            Samples.account("1", "Dollars", "checking", "100"),
            Samples.account("2", "Euros", "checking", "50", currency: "EUR"),
        ])
        #expect(headings(lines) == ["Banking, 2 accounts, Mixed currencies"])
    }

    @Test func hiddenAndClosedAccountsCountInTheirOwnTypesGroup() {
        let lines = AccountLine.list([
            Samples.account("a-1", "Everyday Checking", "checking", "100"),
            Samples.account("a-cc", "Rewards Card", "credit_card", "20"),
            Samples.account("a-2", "Old Card", "credit_card", "5.5", hidden: true),
            Samples.account("a-3", "Closed Savings", "savings", "0.25", closed: true),
        ])
        #expect(
            headings(lines) == [
                "Banking, 2 accounts, $100.25", "Credit cards, 2 accounts, $25.50",
            ])
        #expect(lines[1].lines[1].account?.badges == ["hidden"])
        #expect(lines[0].lines[1].account?.badges == ["closed"])
    }

    @Test func favoritesComeFirstInTheirGroupAndPart() {
        let lines = AccountLine.list([
            Samples.account("1", "Travel Fund", "savings", "10"),
            Samples.account("2", "rainy day", "savings", "10", favorite: true),
            Samples.account("3", "Joint Checking", "checking", "10", favorite: true),
            Samples.account("4", "Roth IRA", "brokerage", "10", group: "retirement"),
            Samples.account("5", "Taxable", "brokerage", "10"),
            Samples.account("6", "401k", "brokerage", "10", group: "retirement", favorite: true),
        ])
        #expect(lines[0].lines.map(\.name) == ["Joint Checking", "rainy day", "Travel Fund"])
        #expect(
            lines[1].lines.map { $0.lines.map(\.name) } == [["Taxable"], ["401k", "Roth IRA"]])
    }

    @MainActor @Test func foldsAreRememberedAndNothingReadableMeansAllOpen() throws {
        let preferences = MemoryDefaults()
        var folds = AccountFolds(preferences)
        #expect(folds.folded.isEmpty)
        folds.set("group.loans", folded: true)
        folds.set("group.banking", folded: true)
        folds.set("group.loans", folded: false)
        #expect(AccountFolds(preferences).folded == ["group.banking"])
        preferences.set(["not": "a list"], forKey: "AccountsFolded")
        #expect(AccountFolds(preferences).folded.isEmpty)
    }

    @Test func theServersAnswerBecomesTheList() async throws {
        let purser = PurserClient(SyntheticBackend(rows: 20))
        let found = try await purser.call {
            try await $0.listAccounts(
                query: .init(includeBalances: true, includeHidden: true, includeClosed: true)
            ).ok.body.json
        }.map(ListedAccount.init)
        #expect(found.filter(\.isHidden).map(\.summary.name) == ["Old Rewards Card"])
        #expect(found.filter(\.isClosed).map(\.summary.name) == ["Holiday Savings"])
        let home = try #require(found.first { $0.summary.type == "property" })
        #expect(home.path == "assets.home" && home.assetKind != nil)
        let fed = try #require(found.first { $0.provider != nil })
        #expect(fed.syncedThrough(values) == "SimpleFIN" && fed.summary.connection != nil)
    }
}
