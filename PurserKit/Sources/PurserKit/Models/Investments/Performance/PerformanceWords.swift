import Foundation
import PurserAPI

typealias PerfBenchmark = Components.Schemas.PerfBenchmarkOut

/// The words of the figures of a period. The server works out every figure.
extension Values {
    static let targetMix = "mix:target"

    /// `you did 1.28 points better`
    func difference(_ points: String) -> String {
        guard let points = Money(points), !points.isZero else { return "you did the same" }
        let size = (points.isNegative ? points.negated : points).decimal.formatted(
            Decimal.FormatStyle(locale: locale).precision(.fractionLength(0...4)))
        return "you did \(size) points \(points.isNegative ? "worse" : "better")"
    }

    /// `60% VTI, 40% BND; today's target applied to the whole period`
    func targetMix(_ benchmark: PerfBenchmark) -> String {
        let legs = (benchmark.legs ?? []).map { "\(plainPercent($0.weight)) \($0.symbol ?? "?")" }
        return [legs.joined(separator: ", "), benchmark.note ?? ""].filter { !$0.isEmpty }
            .joined(separator: "; ")
    }

    /// A share the server sends with one place: `54.0%`.
    func shareText(_ share: String?) -> String {
        share.map { percent($0, places: 1) } ?? Self.missing
    }

    /// `+3.2 pts`, always with one place.
    func driftPoints(_ text: String) -> String {
        guard let points = Money(text) else { return text }
        let digits = points.decimal.formatted(
            Decimal.FormatStyle(locale: locale).precision(.fractionLength(1)))
        return (points.isNegative || points.isZero ? "" : "+") + digits + " pts"
    }

    /// `+3.2 pts · +$12,400.00`: how far a class is from its target. A number, and never a word on
    /// what to do about it.
    func drift(points: String?, value: String?, currency: String) -> String {
        let parts = [
            points.map(driftPoints),
            Money(value).map { money($0, currency: currency, sign: .always) },
        ].compactMap(\.self)
        return parts.isEmpty ? Self.missing : parts.joined(separator: " · ")
    }
}

/// A line above the chart: why something has no figures, and the place where that is changed.
public struct PerformanceNotice: Hashable, Sendable {
    public enum Place: Hashable, Sendable { case allocation, marketData }

    public let text: String
    public let place: Place?

    init(_ text: String, _ place: Place? = nil) {
        self.text = text
        self.place = place
    }

    /// What there is to say of what the period is compared with.
    static func of(
        _ benchmarks: [PerfBenchmark], scope: String, isAdministrator: Bool, values: Values
    ) -> [PerformanceNotice] {
        benchmarks.compactMap { benchmark in
            let name = values.benchmark(benchmark.symbol)
            let isTarget = benchmark.symbol == Values.targetMix
            if benchmark.endValue != nil {
                return isTarget ? .init("\(name): \(values.targetMix(benchmark)).") : nil
            }
            guard isTarget else {
                let reason = benchmark.reason ?? benchmark._return?.reason
                return .init("\(name): \(values.reason(reason)).")
            }
            switch benchmark.reason {
            case "no_target": return .init("No target mix for \(scope).", .allocation)
            case "no_class_benchmark":
                let classes = (benchmark.legs ?? []).filter { $0.symbol == nil }
                    .map { values.choice(.assetClass, $0._class) }.joined(separator: " and ")
                return isAdministrator
                    ? .init("No ETF is set for \(classes).", .marketData)
                    : .init(
                        "No ETF is set for \(classes): ask an admin to set one in "
                            + "Settings → Market data.")
            case "scope_only":
                return .init("\(name) compares a whole scope, not a row, a holding or a lot.")
            default: return .init("\(name): \(values.reason(benchmark.reason)).")
            }
        }
    }
}
