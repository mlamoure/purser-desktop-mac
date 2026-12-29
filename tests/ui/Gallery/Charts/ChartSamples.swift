import Foundation
import PurserKit

/// Balance charts the recorded answers do not have: one that crosses its minimum, one whose
/// forecast fails and one with no history. Synthetic, and the same in every run.
enum ChartSamples {
    static let minimum = "sample-minimum"
    static let failing = "sample-failing"
    static let empty = "sample-empty"

    private static let today = LedgerDay("2026-12-26")!

    static func backend() -> SyntheticBackend {
        let backend = SyntheticBackend(rows: 10)
        for account in [minimum, failing, empty] {
            backend.answer("/accounts/\(account)/charts/balance") { request in
                let query = { (name: String) in request.query.first { $0.name == name }?.value }
                let forecast = query("forecast").flatMap { Int($0) }
                if account == failing, forecast != nil {
                    let detail = #"{"detail":"The server could not answer just now."}"#
                    return APIAnswer(status: 500, etag: nil, body: Data(detail.utf8))
                }
                let body = try JSONSerialization.data(
                    withJSONObject: chart(
                        history: query("history") ?? "3m", forecast: forecast,
                        isEmpty: account == empty), options: .sortedKeys)
                return APIAnswer(status: 200, etag: nil, body: body)
            }
        }
        return backend
    }

    private static func amount(_ cents: Int) -> String {
        "\(cents < 0 ? "-" : "")\(abs(cents) / 100).\(String(format: "%02d", abs(cents) % 100))00"
    }

    /// Paid on the 1st and the 15th, rent on the 3rd, a card on the 20th, and spending between.
    private static func change(_ day: LedgerDay) -> Int {
        let everyday = -((day.ordinal * 37) % 60) * 100
        return switch day.day {
        case 1, 15: 215_000 + everyday
        case 3: -189_500 + everyday
        case 20: -61_240 + everyday
        default: everyday
        }
    }

    private static func chart(history: String, forecast: Int?, isEmpty: Bool) -> [String: Any] {
        let length = ["1m": 30, "3m": 91, "6m": 182][history] ?? 182
        var cents = 380_000
        var points: [[String: Any]] = []
        for back in stride(from: length, through: 0, by: -1) {
            let day = today.adding(days: -back)
            if back < length { cents += change(day) }
            points.append(["date": day.iso, "value": amount(cents), "forecast": false])
        }
        let (opening, current) = (points[0], cents)
        var markers: [[String: Any]] = [
            ["kind": "minimum_balance", "value": "1200.0000"],
            ["kind": "today", "date": today.iso, "index": length],
        ]
        var lowest = (index: 0, cents: Int.max)
        for index in points.indices {
            let value = Int(
                (Decimal(string: points[index]["value"] as! String)! * 100).description)!
            if value < lowest.cents { lowest = (index, value) }
        }
        var (scheduled, spread) = (0, 0)
        if let forecast {
            for ahead in 0...forecast {
                let day = today.adding(days: ahead)
                let events = ahead == 0 ? [] : bills(day)
                cents += events.map(\.cents).reduce(0, +)
                spread += events.contains(where: \.isEstimate) ? 9_000 : 0
                if !events.isEmpty {
                    markers.append(["kind": "scheduled", "date": day.iso, "index": points.count])
                    scheduled += events.count
                }
                if cents < lowest.cents { lowest = (points.count, cents) }
                points.append([
                    "date": day.iso, "value": amount(cents), "forecast": true,
                    "low": amount(cents - spread), "high": amount(cents + spread),
                    "events": events.map(\.json),
                ])
            }
        }
        let low = points[lowest.index]
        markers.append([
            "kind": "lowest", "date": low["date"]!, "value": low["value"]!, "index": lowest.index,
        ])
        let isBelow = lowest.cents < 120_000
        var tiles: [String: Any] = [
            "change": amount(current - 380_000), "opening": opening, "current": amount(current),
            "lowest": [
                "date": low["date"]!, "value": low["value"]!, "forecast": low["forecast"]!,
                "below_minimum": isBelow ? amount(120_000 - lowest.cents) as Any : NSNull(),
            ],
        ]
        if forecast != nil {
            tiles["at_end"] = [
                "date": points[points.count - 1]["date"]!, "value": amount(cents),
            ]
        }
        let first = points.first { Decimal(string: $0["value"] as! String)! < 1200 }
        return [
            "currency": "USD", "owed": false, "today": today.iso, "history": history,
            "forecast": forecast as Any? ?? NSNull(), "method": "postings",
            "first_activity": isEmpty ? NSNull() as Any : "2026-06-27",
            "ranges": ["1m", "3m", "6m"],
            "points": isEmpty ? [] : points, "markers": isEmpty ? [] : markers,
            "alerts": first.map {
                [
                    [
                        "kind": "below_minimum", "date": $0["date"]!, "threshold": "1200.0000",
                        "opening": false,
                    ]
                ]
            } ?? [],
            "tiles": tiles,
            "footnote": forecast == nil
                ? NSNull()
                : ["scheduled_count": scheduled, "flat": false, "banded": true] as [String: Any],
        ]
    }

    private struct Bill {
        let name: String
        let label: String
        let cents: Int
        var isEstimate = false

        var json: [String: Any] {
            [
                "label": label, "payee": name, "overdue": false,
                "amount": ChartSamples.amount(cents),
                "basis": isEstimate ? "rolling_avg_3" : "fixed",
                "certainty": ["amount_estimated": isEstimate],
            ]
        }
    }

    private static func bills(_ day: LedgerDay) -> [Bill] {
        switch day.day {
        case 30: [Bill(name: "Example Insurance", label: "Home insurance", cents: -31_800)]
        case 1, 15: [Bill(name: "Example Company", label: "Paycheck", cents: 215_000)]
        case 3:
            [
                Bill(name: "Example Rentals", label: "Rent", cents: -189_500),
                Bill(name: "Example Power", label: "Electricity", cents: -9_500, isEstimate: true),
            ]
        case 9:
            [Bill(name: "Example Market", label: "Weekly shop", cents: -48_000, isEstimate: true)]
        case 12: [Bill(name: "Example Roofing", label: "Roof repair", cents: -480_000)]
        case 20: [Bill(name: "Example Card", label: "Card payment", cents: -61_240)]
        default: []
        }
    }
}
