import Foundation
import Testing

@testable import PurserKit

@Suite struct EstimateDetailsTests {
    private func items(_ certainty: String) throws -> [EstimateDetails.Item] {
        try Coding.decoder.decode(
            EstimateDetails.self,
            from: Data(
                """
                {"currency":"USD","points":[
                {"date":"2026-12-01","forecast":false,"events":[]},
                {"date":"2026-12-20","forecast":true,"events":[{"label":"Water bill",
                "amount":"-61.2000","basis":null,"certainty":\(certainty)}]}]}
                """.utf8)
        ).items(sampleValues)
    }

    private let estimated = """
        {"status":"estimated","amount_estimated":true,"date_estimated":false,
        "amount":{"state":"estimated","source":"history","as_of":"2026-12-01","note":"Three bills",
        "evidence_value":"-58.0000"},
        "date":{"state":"confirmed","source":"user","as_of":null,"note":null},
        "original":{"amount":"-60.0000","date":"2026-12-19","amount_basis":"fixed",
        "as_of":"2026-11-20","backfilled":false},
        "slot":{"schedule_id":"s1","occurrence_date":"2026-12-19"}}
        """

    @Test func onlyTheDaysAheadAreListed() throws {
        let plain = try items("null")
        #expect(plain.map(\.name) == ["Water bill"])
        #expect(plain[0].day == "Dec 20, 2026" && plain[0].amount == "-$61.20")
        #expect(plain[0].calculation == "Amount calculation: not recorded")
        #expect(plain[0].certainty == nil && plain[0].slot == nil)
    }

    @Test func anEstimateSaysWhatItRestsOn() throws {
        let item = try items(estimated)[0]
        #expect(item.isEstimate && item.amount == "≈ \u{2212}$61.20")
        #expect(item.certainty?.hasSuffix("· amount estimated") == true)
        #expect(item.evidence.count == 3)
        #expect(item.evidence[0].contains("as of Dec 1, 2026. Three bills"))
        #expect(item.evidence[0].contains("Evidence was recorded against -$58.00;"))
        #expect(item.evidence[1].hasSuffix("as of not recorded."))
        #expect(item.evidence[2].hasPrefix("Original estimate: -$60.00 on Dec 19, 2026"))
        #expect(item.slot?.occurrenceDate == "2026-12-19")
    }

    @Test func evidenceNeedsADayAndANote() throws {
        let slot = try #require(try items(estimated)[0].slot)
        var evidence = OccurrenceEvidence()
        #expect(evidence.request(for: slot) == nil)
        evidence.asOf = LedgerDay("2026-12-12")
        evidence.note = " The bill came "
        let request = try #require(evidence.request(for: slot))
        #expect(request.method == "PATCH")
        #expect(request.path == "/schedules/s1/occurrences/2026-12-19/certainty")
        #expect(
            request.body
                == .json([
                    "amount": [
                        "state": "estimated", "source": "user", "as_of": "2026-12-12",
                        "note": "The bill came",
                    ]
                ]))
        evidence.note = String(repeating: "x", count: 501)
        #expect(evidence.request(for: slot) == nil)
    }
}
