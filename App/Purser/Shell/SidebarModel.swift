import Foundation
import PurserKit

/// A row of the sidebar.
struct SidebarRow: Hashable, Identifiable, Sendable {
    enum ID: Hashable {
        case page(Route)
        case group(String)
        /// Brokerage, Retirement or Other, above their accounts.
        case part(String)
        case account(String)
        /// Why there are no accounts.
        case note
    }

    enum Trailing: Hashable {
        case none
        /// Nothing at zero.
        case count(Int)
        case amount(Money?, currency: String)
        case words(String)
    }

    let id: ID
    let title: String
    var symbol: String?
    var isFavorite = false
    var trailing = Trailing.none
    var children: [SidebarRow] = []

    /// Where a click goes. Nil for a row that is only a heading.
    var route: Route? {
        switch id {
        case .page(let route): route
        case .account(let id): .account(id, transaction: nil)
        case .group, .part, .note: nil
        }
    }

    /// The whole row for VoiceOver: "Favorite, Savings, $737.50".
    func spoken(_ values: Values) -> String {
        var parts = [title]
        if isFavorite { parts.insert("Favorite", at: 0) }
        switch trailing {
        case .none: break
        case .count(let count):
            if count > 0 { parts.append(values.count(count, "item", "items")) }
        case .amount(let money, let currency):
            parts.append(
                money == nil ? "balance not known" : values.spokenMoney(money, currency: currency))
        case .words(let words): parts.append(words)
        }
        return parts.joined(separator: ", ")
    }
}

/// Everything the sidebar draws, so that a change of anything else redraws nothing.
struct SidebarModel: Equatable, Sendable {
    var rows: [SidebarRow]
    var values: Values
    /// "Live updates: on"
    var live: String?
    var bankSync: AppSession.BankSync
    var isInert: Bool

    static func == (a: SidebarModel, b: SidebarModel) -> Bool {
        a.rows == b.rows && a.live == b.live && a.bankSync == b.bankSync
            && a.isInert == b.isInert
            && a.values.locale == b.values.locale && a.values.timeZone == b.values.timeZone
    }

    @MainActor init(_ session: AppSession) {
        rows = Self.pages(attention: session.attentionCount) + Self.accounts(session)
        values = session.values
        live = session.reads?.status.words
        bankSync = session.bankSync
        isInert = session.isInert
    }

    static func pages(attention: Int) -> [SidebarRow] {
        Route.pages.map { route in
            SidebarRow(
                id: .page(route), title: route.title, symbol: symbol(route.kind),
                trailing: route == .attention ? .count(attention) : .none)
        }
    }

    @MainActor private static func accounts(_ session: AppSession) -> [SidebarRow] {
        guard session.groups.isEmpty else { return session.groups.map(row) }
        // The web's words.
        if session.hasReadAccounts { return [SidebarRow(id: .note, title: "No accounts yet.")] }
        if session.accountsProblem != nil {
            return [SidebarRow(id: .note, title: "Could not load the accounts.")]
        }
        return []
    }

    static func row(_ group: GroupedAccounts) -> SidebarRow {
        // Two levels at most, so a part's name is a row among the accounts.
        let children =
            group.parts.isEmpty
            ? group.accounts.map(row)
            : group.parts.flatMap { part in
                [
                    SidebarRow(
                        id: .part(part.id), title: part.name, trailing: trailing(part.total))
                ] + part.accounts.map(row)
            }
        return SidebarRow(
            id: .group(group.id), title: group.group.name, trailing: trailing(group.total),
            children: children)
    }

    private static func row(_ account: AccountSummary) -> SidebarRow {
        SidebarRow(
            id: .account(account.id), title: account.name, isFavorite: account.isFavorite,
            trailing: .amount(account.balance, currency: account.currency))
    }

    private static func trailing(_ total: GroupedAccounts.Total) -> SidebarRow.Trailing {
        switch total {
        case .amount(let money, let currency): .amount(money, currency: currency)
        case .mixedCurrencies: .words("Mixed currencies")
        }
    }

    static func symbol(_ kind: Route.Kind) -> String {
        switch kind {
        case .overview: "house"
        case .attention: "bell"
        case .transactions, .selection: "list.bullet"
        case .spending: "chart.pie"
        case .bills: "calendar"
        case .budgets: "target"
        case .investments, .holding: "chart.line.uptrend.xyaxis"
        case .accounts, .account: "building.columns"
        }
    }
}
