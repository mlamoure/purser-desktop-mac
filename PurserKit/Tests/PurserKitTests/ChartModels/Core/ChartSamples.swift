import Foundation

@testable import PurserKit

enum Sample {
    static let values = Values(locale: Locale(identifier: "en_US"), timeZone: .gmt)

    static func json(_ fixture: String) throws -> Data { try SyntheticBackend.fixture(fixture) }

    static func read<T: Decodable>(_ data: Data, as type: T.Type = T.self) throws -> T {
        try Coding.decoder.decode(type, from: data)
    }

    static func balance(_ fixture: String = "balance") throws -> BalanceModel {
        BalanceModel(try read(try json(fixture)), values: values)
    }

    static func balance(_ data: Data) throws -> BalanceModel {
        BalanceModel(try read(data), values: values)
    }

    /// Everything the recorded reads happen not to have: a minimum that is crossed, an estimate's
    /// range, a possible dip, and a day with more on it than a card lists.
    static func warnings(owed: Bool = false, limit: String? = nil) -> Data {
        let limitValue = limit.map { "\"\($0)\"" } ?? "null"
        let alert =
            limit == nil
            ? #"{"kind":"below_minimum","date":"2026-12-18","threshold":"2000.0000","opening":false}"#
            : #"{"kind":"over_limit","date":"2026-12-18","threshold":null,"opening":false}"#
        let minimum =
            limit == nil
            ? #"{"kind":"minimum_balance","date":null,"value":"2000.0000","index":null},"# : ""
        let events = (1...6).map { number in
            """
            {"label":"Bill \(number)","payee":"Example Power","amount":"-\(number)0.0000",
             "basis":"\(number == 1 ? "rolling_avg_3" : "fixed")","overdue":\(number == 2),
             "certainty":{"amount_estimated":\(number == 1)}}
            """
        }.joined(separator: ",")
        return Data(
            """
            {"account_id":"a","currency":"USD","owed":\(owed),"today":"2026-12-13","history":"3m",
             "forecast":30,"method":"postings","first_activity":"2026-01-02",
             "ranges":["all","3m","1m","soon"],"credit_limit":\(limitValue),
             "points":[
              {"date":"2026-09-13","value":"4112.1000","forecast":false},
              {"date":"2026-12-13","value":"3909.2200","forecast":false},
              {"date":"2026-12-13","value":"3909.2200","forecast":true,"events":[]},
              {"date":"2026-12-18","value":"1819.1600","forecast":true,"low":"1700.0000",
               "high":"1900.0000","events":[\(events)]},
              {"date":"2027-01-01","value":"4219.1600","forecast":true,"events":[
               {"label":"To savings","payee":null,"amount":"2400.0000","basis":"fixed",
                "overdue":false}]},
              {"date":"2027-01-12","value":"4219.1600","forecast":true,"events":[]}],
             "markers":[\(minimum)
              {"kind":"\(owed ? "most_owed" : "lowest")","date":"2026-12-18","value":"1819.1600","index":3},
              {"kind":"today","date":"2026-12-13","value":null,"index":1},
              {"kind":"a_new_kind","date":"2026-12-13","value":null,"index":1},
              {"kind":"scheduled","date":"2026-12-18","value":null,"index":3},
              {"kind":"scheduled","date":"2027-01-01","value":null,"index":4}],
             "alerts":[\(alert)],
             "tiles":{"change":"-202.8800","change_pct":"-4.90",
              "opening":{"date":"2026-09-13","value":"4112.1000"},"current":"3909.2200",
              "lowest":{"date":"2026-12-18","value":"1819.1600","forecast":true,
               "below_minimum":\(limit == nil ? "\"180.8400\"" : "null"),
               "over_limit":\(limit == nil ? "null" : "\"319.1600\"")},
              "at_end":{"date":"2027-01-12","value":"4219.1600"},"gain":null},
             "footnote":{"scheduled_count":7,"flat":false,"banded":true,
              "could_dip":{"date":"2026-12-18","value":"1700.0000"}}}
            """.utf8)
    }

    /// Every chart, with the read it came from.
    static func all() throws -> [(name: String, data: Data, model: any ChartModel)] {
        [
            ("balance", try json("balance"), try balance()),
            ("card", try json("balance-card"), try balance("balance-card")),
            ("brokerage", try json("balance-brokerage"), try balance("balance-brokerage")),
            ("warnings", warnings(), try balance(warnings())),
            (
                "limit", warnings(owed: true, limit: "1500"),
                try balance(warnings(owed: true, limit: "1500"))
            ),
            (
                "net worth", try json("net-worth"),
                NetWorthModel(try read(try json("net-worth")), values: values)
            ),
            (
                "spending", try json("spending"),
                SpendingModel(try read(try json("spending")), values: values)
            ),
            (
                "budget", try json("budget"),
                BudgetModel(try read(try json("budget")), values: values)
            ),
        ]
    }
}
