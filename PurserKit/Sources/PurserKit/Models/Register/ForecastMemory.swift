import Foundation

/// The forecast length a person last chose on this Mac, which the next account's chart opens with.
/// Accounts whose chart opens with a forecast share one, the rest another, so that Off on a loan
/// leaves checking's as it is. Off is a choice too.
public struct ForecastMemory {
    private let defaults: UserDefaults

    public init(_ defaults: UserDefaults = .standard) { self.defaults = defaults }

    private static func key(_ type: String) -> String {
        let opens = ChartRequest.opening(account: "", type: type, isClosed: false)
        return "account.forecast.\(opens.forecast == nil ? "other" : "cash")"
    }

    /// The chart as an account's page opens with it. A closed account has no forecast.
    public func opening(_ account: RegisterAccount) -> ChartRequest {
        var request = ChartRequest.opening(
            account: account.id, type: account.type, isClosed: account.isClosed)
        guard !account.isClosed, let days = defaults.object(forKey: Self.key(account.type)) as? Int
        else { return request }
        let length = days == 0 ? nil : days
        if ChartRequest.forecastLengths.contains(length) { request.forecast = length }
        return request
    }

    public func remember(_ days: Int?, type: String) {
        defaults.set(days ?? 0, forKey: Self.key(type))
    }
}
