import Foundation
import PurserAPI
import Testing

@testable import PurserKit

/// The Linux client's `tests/model.rs` for the sidebar's groups, and the web's
/// `AccountsTable.test.tsx` for the favorites.
@Suite struct GroupedAccountsTests {
    private func account(
        _ id: String, _ type: String, _ balance: String?, _ currency: String = "USD",
        group: String? = nil, name: String? = nil, favorite: Bool = false
    ) -> AccountSummary {
        AccountSummary(
            id: id, name: name ?? "Account \(id)", type: type, balance: balance.flatMap(Money.init),
            currency: currency, investmentGroup: group, isFavorite: favorite)
    }

    @Test func accountsGroupAsTheWebSidebarGroupsThem() {
        let groups = GroupedAccounts.list([
            account("1", "loan", "-1000.00"), account("2", "checking", "10.10"),
            account("3", "savings", "0.20"), account("4", "crypto_wallet", "5"),
            account("5", "credit_card", "-3.3333"),
        ])
        #expect(groups.map(\.id) == ["banking", "credit_cards", "loans", "other"])
        #expect(groups[0].group.name == "Banking")
        #expect(groups[0].accounts.map(\.id) == ["2", "3"])
    }

    @Test func totalsAreExactDecimalSums() {
        let total = GroupedAccounts.total([
            account("1", "checking", "0.10"), account("2", "savings", "0.20"),
            account("3", "cash", nil),
        ])
        #expect(total == .amount(Money("0.3")!, currency: "USD"))
        #expect(
            GroupedAccounts.total([
                account("1", "checking", "4210.5500"), account("2", "savings", "12500.00"),
            ]) == .amount(Money("16710.55")!, currency: "USD"))
        #expect(
            GroupedAccounts.total([
                account("1", "loan", "-9999999999999999.9999"),
                account("2", "loan", "-9999999999999999.9999"),
            ]) == .amount(Money("-19999999999999999.9998")!, currency: "USD"))
    }

    @Test func aSumThatCannotBeKeptIsNotKnown() {
        let most = String(repeating: "9", count: 38)
        #expect(
            GroupedAccounts.total([account("1", "checking", most), account("2", "cash", "1")])
                == .amount(nil, currency: "USD"))
    }

    @Test func aGroupOfTwoCurrenciesHasNoTotal() {
        let two = [account("1", "checking", "1.00"), account("2", "checking", "1.00", "eur")]
        #expect(GroupedAccounts.total(two) == .mixedCurrencies)
        let one = [account("1", "checking", "1.00", "eur"), account("2", "checking", "1", "EUR ")]
        #expect(GroupedAccounts.total(one) == .amount(Money("2")!, currency: "EUR"))
    }

    @Test func favoritesComeFirstByName() {
        let groups = GroupedAccounts.list([
            account("a", "checking", "1", name: "Everyday Checking"),
            account("b", "savings", "2", name: "rainy day", favorite: true),
            account("c", "cash", "3", name: "Cash"),
            account("d", "savings", "4", name: "Holiday", favorite: true),
        ])
        #expect(groups[0].accounts.map(\.id) == ["d", "b", "a", "c"])
    }

    @Test func investmentsHavePartsOnlyWhenThereIsMoreThanOne() {
        let ira = account("i", "brokerage", "5", group: "retirement")
        let plain = account("p", "brokerage", "7")
        let liked = account("l", "brokerage", "1", group: "brokerage", favorite: true)
        #expect(GroupedAccounts.list([plain, liked])[0].parts.isEmpty)

        let group = GroupedAccounts.list([ira, plain, liked])[0]
        #expect(group.parts.map(\.name) == ["Brokerage", "Retirement"])
        #expect(group.parts[0].accounts.map(\.id) == ["l", "p"])
        #expect(group.parts[0].total == .amount(Money("8")!, currency: "USD"))
        #expect(group.accounts.map(\.id) == ["l", "p", "i"])
        #expect(group.total == .amount(Money("13")!, currency: "USD"))
    }

    @Test func hiddenAndClosedAccountsAreLeftOut() throws {
        let fixture = try SyntheticBackend.fixture("accounts")
        var list = try Coding.decoder.decode(
            [Components.Schemas.AccountOut].self, from: fixture)
        let all = list.count
        list[0].hiddenAt = Date()
        list[1].closedAt = Date()
        #expect(list.compactMap(AccountSummary.init).count == all - 2)
    }
}
