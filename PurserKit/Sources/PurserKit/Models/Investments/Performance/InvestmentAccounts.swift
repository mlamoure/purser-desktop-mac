import Foundation
import Observation
import PurserAPI

/// Whose investments a view shows: every account, a group of them, or one. The holdings know which
/// groups there are, and what an account is called is its own page's read.
@MainActor @Observable public final class InvestmentAccounts {
    /// The account whose page this is. Nil for Investments.
    public let account: String?
    @ObservationIgnored public let choices: InvestmentChoices
    @ObservationIgnored private let session: AppSession
    private let portfolio = SpendingPart<InvestmentScope, PortfolioRead>()
    private let info = SpendingPart<Bool, Components.Schemas.AccountOut>()
    /// A remembered group that no account is in any more.
    private var unused: String?

    init(account: String?, choices: InvestmentChoices, session: AppSession) {
        self.account = account
        self.choices = choices
        self.session = session
    }

    var isPaused = false {
        didSet {
            portfolio.isPaused = isPaused
            info.isPaused = isPaused
        }
    }

    func read(from reads: Reads) {
        forgetUnusedGroup()
        if let account {
            info.read(.get("/accounts/\(account)"), about: true, from: reads)
        } else {
            portfolio.read(
                .portfolio(
                    scope, grouping: .account, period: nil, benchmarks: nil, asOf: nil),
                about: scope, from: reads)
        }
    }

    // MARK: The period

    /// One of the periods, or two days of the person's own.
    public enum Span: Hashable, Sendable {
        case period(InvestmentPeriod)
        case custom
    }

    /// Two days are asked for, though none is chosen yet.
    private var isCustom = false

    public var span: Span {
        get { choices.start != nil || isCustom ? .custom : .period(choices.period) }
        set {
            switch newValue {
            case .period(let period):
                isCustom = false
                choices.period = period
            case .custom: isCustom = true
            }
        }
    }

    /// Whether the first and the last day are shown as fields. A period can end on a past day too.
    public var showsDays: Bool { span == .custom || choices.asOf != nil }

    // MARK: Whose

    /// A group with no open account is not asked for: it reads as every account.
    var scope: InvestmentScope {
        if let account { return .account(account) }
        guard let group = choices.group, group != unused else { return .all }
        return .group(group)
    }

    private func forgetUnusedGroup() {
        guard account == nil, let group = choices.group, group != unused, !portfolio.isStale,
            portfolio.answer?.subject == .group(group), !groups.contains(group)
        else { return }
        unused = group
    }

    /// The groups that have accounts, by the server's names.
    public var groups: [String] {
        (portfolio.answer?.value.groups ?? []).compactMap { $0.value1?.rawValue ?? $0.value2 }
    }

    /// `3 accounts`
    public var subtitle: String? {
        guard account == nil, let read = portfolio.answer?.value else { return nil }
        return session.values.count(read.accounts.count, "account", "accounts")
    }

    /// There is no brokerage account at all.
    public var isEmpty: Bool {
        guard account == nil, let read = portfolio.answer?.value else { return false }
        return read.accounts.isEmpty && read.groups.isEmpty
    }

    public var isClosed: Bool { info.answer?.value.closedAt != nil }
    /// Whether the account can be changed is not known before it is read.
    var isKnown: Bool { account == nil || info.answer != nil }
    /// An account's own, or the one that all the accounts share. These reads do not say it.
    public var currency: String {
        if account != nil { return info.answer?.value.currency ?? Values.unknownCurrency }
        let all = Set(portfolio.answer?.value.totals.map(\.currency) ?? [])
        return all.count == 1 ? all.first! : Values.unknownCurrency
    }

    /// `All accounts`, `Retirement accounts` or the account's name.
    var name: String {
        switch scope {
        case .all: "All accounts"
        case .group(let group): "\(session.values.choice(.investmentGroup, group)) accounts"
        case .account: info.answer?.value.name ?? "this account"
        }
    }

    /// The same in a title, where a group needs no more than its name.
    var title: String {
        if case .group(let group) = scope {
            return session.values.choice(.investmentGroup, group)
        }
        return name
    }
}
