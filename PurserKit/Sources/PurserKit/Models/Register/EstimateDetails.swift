import Foundation

/// What a balance chart's forecast expects, occurrence by occurrence: how each amount is worked
/// out and how sure it is (the web's "Upcoming and estimate details"). It reads the chart's own
/// request, so the sheet and the chart are one read.
public struct EstimateDetails: Decodable, Sendable {
    let currency: String
    let points: [Point]

    struct Point: Decodable, Sendable {
        let date: LedgerDay
        let forecast: Bool
        let events: [Event]?
    }

    struct Event: Decodable, Sendable {
        let label: String
        let amount: Money
        let basis: String?
        let certainty: Certainty?
    }

    struct Certainty: Decodable, Sendable {
        let status: String
        let amountEstimated: Bool
        let dateEstimated: Bool
        let amount: Dimension
        let date: Dimension
        let original: Original?
        let actual: Actual?
        let slot: Slot?

        enum CodingKeys: String, CodingKey {
            case status, amount, date, original, actual, slot
            case amountEstimated = "amount_estimated"
            case dateEstimated = "date_estimated"
        }
    }

    struct Dimension: Decodable, Sendable {
        let state: String
        let source: String
        let asOf: String?
        let note: String?
        let evidenceValue: String?

        enum CodingKeys: String, CodingKey {
            case state, source, note
            case asOf = "as_of"
            case evidenceValue = "evidence_value"
        }
    }

    struct Original: Decodable, Sendable {
        let amount: Money
        let date: String
        let amountBasis: String
        let asOf: String
        let backfilled: Bool

        enum CodingKeys: String, CodingKey {
            case amount, date, backfilled
            case amountBasis = "amount_basis"
            case asOf = "as_of"
        }
    }

    struct Actual: Decodable, Sendable {
        let status: String
        let date: String
        let amount: Money?
    }

    /// One occurrence of a schedule: what evidence is about.
    public struct Slot: Decodable, Hashable, Sendable {
        public let scheduleID: String
        /// Its own day, which may not be the one it lands on.
        public let occurrenceDate: String

        enum CodingKeys: String, CodingKey {
            case scheduleID = "schedule_id"
            case occurrenceDate = "occurrence_date"
        }
    }

    // MARK: In words

    public struct Item: Hashable, Sendable, Identifiable {
        public let id: Int
        public let day: String
        public let name: String
        public let amount: String
        public let isEstimate: Bool
        /// `Amount calculation: 3-payment average`
        public let calculation: String
        /// `Estimate · amount estimated`
        public let certainty: String?
        /// Where the amount and the date come from, a sentence each.
        public let evidence: [String]
        /// Nil for one that takes no evidence here.
        public let slot: Slot?
    }

    public func items(_ values: Values) -> [Item] {
        let events = points.filter(\.forecast).flatMap { point in
            (point.events ?? []).map { (point.date, $0) }
        }
        return events.enumerated().map { index, entry in
            let (day, event) = entry
            let isEstimate = event.certainty?.amountEstimated ?? false
            let basis = event.basis.map { values.choice(.amountBasis, $0) } ?? "not recorded"
            return Item(
                id: index, day: values.day(day), name: event.label,
                amount: isEstimate
                    ? values.estimate(event.amount, currency: currency)
                    : values.money(event.amount, currency: currency),
                isEstimate: isEstimate, calculation: "Amount calculation: \(basis)",
                certainty: event.certainty.map { $0.words(values) },
                evidence: event.certainty.map { $0.evidence(values, currency: currency) } ?? [],
                slot: event.certainty?.slot)
        }
    }
}

extension EstimateDetails.Certainty {
    fileprivate func words(_ values: Values) -> String {
        let parts: [String?] = [
            values.choice(.certainty, status), amountEstimated ? "amount estimated" : nil,
            dateEstimated ? "date estimated" : nil,
        ]
        return parts.compactMap(\.self).joined(separator: " · ")
    }

    fileprivate func evidence(_ values: Values, currency: String) -> [String] {
        func day(_ text: String) -> String {
            LedgerDay(String(text.prefix(10))).map { values.day($0) } ?? text
        }
        func sentence(_ name: String, _ part: EstimateDetails.Dimension) -> String {
            let state = values.choice(.evidenceState, part.state)
            let source = values.choice(.evidenceSource, part.source)
            let asOf = part.asOf.map(day) ?? "not recorded"
            return ["\(name): \(state) · \(source) · as of \(asOf).", part.note?.nonblank]
                .compactMap(\.self).joined(separator: " ")
        }
        var lines = [sentence("Amount", amount), sentence("Date", date)]
        if let value = amount.evidenceValue.flatMap({ Money($0) }) {
            lines[0] +=
                " Evidence was recorded against \(values.money(value, currency: currency)); "
                + "the current value is estimated."
        }
        if let original {
            let name = original.backfilled ? "First retained snapshot" : "Original estimate"
            let basis = values.choice(.amountBasis, original.amountBasis)
            lines.append(
                "\(name): \(values.money(original.amount, currency: currency)) on "
                    + "\(day(original.date)) · \(basis) · captured \(day(original.asOf))")
        }
        if let actual {
            lines.append(
                "Linked \(values.choice(.transactionStatus, actual.status).lowercased()) "
                    + "transaction: \(values.money(actual.amount, currency: currency)) on "
                    + "\(day(actual.date)).")
        }
        if status == "pending_review" {
            lines.append(
                "This is a proposed match, not confirmation. Its bank movement already contributes "
                    + "to the forecast where applicable.")
        }
        return lines
    }
}

/// What the person knows about one occurrence's amount or date (the web's "Update evidence").
public struct OccurrenceEvidence: Hashable, Sendable {
    public enum Dimension: String, CaseIterable, Sendable { case amount, date }

    public var dimension = Dimension.amount
    /// `estimated` or `confirmed`
    public var state = "estimated"
    public var source = "user"
    public var asOf: LedgerDay?
    public var note = ""

    public init(asOf: LedgerDay? = nil) { self.asOf = asOf }

    /// The server takes a note of 1 to 500 characters.
    public static let longestNote = 500

    public static let explanation =
        "The forecast amount and date stay unchanged. Only this dimension of this occurrence "
        + "changes. Confirmation does not post a transaction."

    /// Nil while something is missing.
    public func request(for slot: EstimateDetails.Slot) -> APIRequest? {
        guard let asOf, let note = note.nonblank, note.count <= Self.longestNote else { return nil }
        return .json(
            "PATCH", "/schedules/\(slot.scheduleID)/occurrences/\(slot.occurrenceDate)/certainty",
            [
                dimension.rawValue: [
                    "state": .string(state), "source": .string(source), "as_of": .string(asOf.iso),
                    "note": .string(note),
                ]
            ])
    }
}
