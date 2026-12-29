import Foundation
import Observation

/// What the pages of investments show, chosen once for all of them: Holdings, Performance and the
/// others, and an account's own. All but the day is remembered on this Mac.
@MainActor @Observable public final class InvestmentChoices {
    /// The group of accounts, by the server's name. Nil for all of them.
    public var group: String? { didSet { if group != oldValue { save() } } }
    public var grouping: HoldingsGrouping { didSet { if grouping != oldValue { save() } } }
    public var period: InvestmentPeriod {
        didSet {
            start = nil
            if period != oldValue { save() }
        }
    }
    /// The first day of a period of the person's own, in place of `period`.
    public var start: LedgerDay?
    /// The day the figures are of. Nil for today, whichever day that is.
    public var asOf: LedgerDay?
    /// What to compare with: nil for the server's own choice, empty for nothing.
    public var benchmarks: [String]?

    @ObservationIgnored private let preferences: UserDefaults
    @ObservationIgnored private var isRestoring = false
    @ObservationIgnored private static let key = "investments.view"

    private struct Remembered: Codable {
        var group: String?
        var grouping: String?
        var period: String?
    }

    public init(preferences: UserDefaults) {
        self.preferences = preferences
        let known =
            preferences.data(forKey: Self.key).flatMap {
                try? JSONDecoder().decode(Remembered.self, from: $0)
            } ?? Remembered()
        group = known.group.flatMap { Self.groups.contains($0) ? $0 : nil }
        grouping = known.grouping.flatMap(HoldingsGrouping.init) ?? .account
        period = known.period.flatMap(InvestmentPeriod.init) ?? .year
    }

    private static let groups = ["brokerage", "retirement", "other"]

    /// What one window shows, for it to restore: the next one opens as the last was chosen.
    public struct Saved: Codable, Equatable, Sendable {
        var group: String?
        var grouping: String
        var period: String
        var asOf: String?
        var benchmarks: [String]?
    }

    public var saved: Saved {
        Saved(
            group: group, grouping: grouping.rawValue, period: period.rawValue, asOf: asOf?.iso,
            benchmarks: benchmarks)
    }

    public func restore(_ saved: Saved) {
        isRestoring = true
        defer { isRestoring = false }
        group = saved.group.flatMap { Self.groups.contains($0) ? $0 : nil }
        grouping = HoldingsGrouping(rawValue: saved.grouping) ?? grouping
        period = InvestmentPeriod(rawValue: saved.period) ?? period
        asOf = saved.asOf.flatMap { LedgerDay($0) }
        benchmarks = saved.benchmarks
    }

    private func save() {
        guard !isRestoring else { return }
        let now = Remembered(group: group, grouping: grouping.rawValue, period: period.rawValue)
        if let data = try? JSONEncoder().encode(now) { preferences.set(data, forKey: Self.key) }
    }

    /// A day chosen in the field: today means whichever day it is.
    public func choose(_ day: LedgerDay, today: LedgerDay?) { asOf = day == today ? nil : day }
}

/// What a page of investments is about.
public enum InvestmentScope: Hashable, Sendable {
    case all
    case group(String)
    case account(String)

    /// An account says it all: the group it is in is not sent with it.
    var query: [(String, String)] {
        switch self {
        case .all: []
        case .group(let group): [("group", group)]
        case .account(let account): [("account", account)]
        }
    }
}

extension APIRequest {
    /// Every holding of the scope. The period is asked for only when a column shows it.
    static func portfolio(
        _ scope: InvestmentScope, grouping: HoldingsGrouping, period: InvestmentPeriod?,
        benchmarks: [String]?, asOf: LedgerDay?
    ) -> APIRequest {
        var query = scope.query
        if case .account = scope {} else { query.append(("group_by", grouping.rawValue)) }
        if let period {
            query.append(("period", period.rawValue))
            if let benchmarks { query.append(("benchmark", benchmarks.first ?? "none")) }
        }
        if let asOf { query.append(("as_of", asOf.iso)) }
        return .get("/holdings/portfolio", query: query)
    }

    /// The figures of a period: of the scope, or of one holding in an account.
    static func performance(
        _ scope: InvestmentScope, symbol: String? = nil, period: InvestmentPeriod,
        benchmarks: [String]?, asOf: LedgerDay? = nil, chart: Bool = true
    ) -> APIRequest {
        var query = scope.query
        if let symbol { query.append(("symbol", symbol)) }
        query.append(("period", period.rawValue))
        if let asOf { query.append(("end", asOf.iso)) }
        if let benchmarks {
            let chosen = benchmarks.isEmpty ? ["none"] : Array(benchmarks.prefix(2))
            query += chosen.map { ("benchmark", $0) }
        }
        if chart { query.append(("chart", "true")) }
        return .get("/investments/performance", query: query)
    }
}
