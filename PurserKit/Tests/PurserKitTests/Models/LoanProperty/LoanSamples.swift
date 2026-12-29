import Foundation

@testable import PurserKit

/// The recorded loans and properties, and the web's own fixture (`loanTestFixtures.ts`).
enum LoanSamples {
    static let values = OptionSamples.values
    static let today = OptionSamples.today

    static let mortgage = "954e3624-86ac-4b28-8f43-6a2f1f435151"
    static let home = "66d8bed1-c626-47cf-b5f1-ce7ab2751c4a"

    /// Of the accounts that only the household of every loan has.
    static func number(of name: String) -> String {
        SyntheticLoanProperty.others.first { $0.detail["name"]?.stringValue == name }?
            .detail.number ?? ""
    }

    @MainActor static func read<T: Decodable & Sendable>(_ path: String, as type: T.Type)
        async throws -> T
    {
        try await PurserClient(SyntheticBackend(rows: 60, scene: .loans)).get(
            .get(path), as: type)
    }

    static func day(_ iso: String) -> LedgerDay { LedgerDay(iso)! }

    // MARK: The web's fixture

    private static func curve(_ end: String, _ interest: String, _ total: String) -> JSONValue {
        [
            "points": [
                point("2026-12-12", "421744.72", "102470.76"),
                point("2027-01-31", "420500.00", "104711.28"), point(end, "0.00", total),
            ],
            "projected_payoff_on": .string(end), "interest_still_to_pay": .string(interest),
            "balance_grows": false, "balloon": nil,
        ]
    }

    static func point(_ day: String, _ owed: String, _ interest: String) -> JSONValue {
        [
            "date": .string(day), "balance_owed": .string(owed),
            "cumulative_interest": .string(interest),
        ]
    }

    private static func row(
        _ kind: String, _ paid: String, _ payoff: String, _ interest: String, _ months: JSONValue,
        _ less: JSONValue
    ) -> JSONValue {
        [
            "kind": .string(kind), "balance_grows": false, "paid_per_period": .string(paid),
            "projected_payoff_on": .string(payoff), "interest_still_to_pay": .string(interest),
            "months_sooner": months, "interest_less": less,
        ]
    }

    static let rows: [JSONValue] = [
        row("required", "2807.41", "2052-02-01", "425946.19", nil, nil),
        row("scheduled", "3107.41", "2047-01-01", "326969.99", 61, "98976.20"),
    ]

    static let curves: [String: JSONValue] = [
        "required": curve("2052-02-01", "425946.19", "528416.95"),
        "scheduled": curve("2047-01-01", "326969.99", "429440.75"),
        "original": [
            "points": [
                point("2023-03-24", "450000.00", "0.00"),
                point("2026-10-31", "431000.00", "84500.00"),
                point("2026-11-30", "430000.00", "86800.00"),
                point("2053-05-01", "0.00", "560672.48"),
            ],
            "projected_payoff_on": "2053-05-01", "interest_still_to_pay": "560672.48",
            "balance_grows": false, "balloon": nil,
        ],
        "what_if": nil,
    ]

    static let payoff: JSONValue = [
        "account_id": "loan-1", "currency": "USD", "as_of": "2026-12-12",
        "balance_owed": "421744.72", "kind": "mortgage", "started_on": "2023-03-24",
        "term_months": 360, "payment_frequency": "monthly", "rate_type": "fixed",
        "current_annual_rate": "6.3750",
        "secured_by": ["id": "property-1", "name": "Example home"],
        "scheduled_payment": "3107.41", "scheduled_on": "2027-01-01",
        "scheduled_cadence": "monthly", "required_payment": "2807.4100",
        "next_due_on": "2027-01-01", "next_due_amount": "2807.4100", "interest_only_until": nil,
        "balloon_on": nil, "next_rate_change_on": nil, "assumes_no_draws": false, "year": 2026,
        "interest_paid_to_date": "102470.76", "interest_paid_ytd": "27236.71",
        "interest_still_to_pay": "326969.99", "lifetime_interest_saved": "131000",
        "projected_payoff_on": "2047-01-01", "original_payoff_on": "2053-05-01",
        "caps_payoff_on": nil, "has_payment_schedule": true,
        "history": [
            point("2026-10-31", "425000.00", "97968.54"),
            point("2026-11-30", "424000.00", "100218.26"),
            point("2026-12-12", "421744.72", "102470.76"),
        ],
        "curves": .object(curves), "comparison": .array(rows), "what_if": nil,
    ]

    static let whatIf: [String: JSONValue] = [
        "extra": "0", "once_amount": "10000.00", "once_on": "2027-03-01", "recast": true,
        "rate": nil, "months_sooner": 11, "interest_less": "24347.54",
    ]

    static func scenario(_ more: [String: JSONValue] = [:]) -> JSONValue {
        payoff.with([
            "curves": .object(
                curves.merging(["what_if": curve("2046-02-01", "302622.45", "405093.21")]) { $1 }),
            "comparison": .array(
                rows + [
                    row("what_if", "3107.41", "2046-02-01", "302622.45", 72, "123323.74")
                ]),
            "what_if": .object(whatIf.merging(more) { $1 }),
        ])
    }
}

extension JSONValue {
    var loan: LoanPayoff { get throws { try decode(LoanPayoff.self) } }
}
