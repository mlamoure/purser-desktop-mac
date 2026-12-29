import Foundation
import Testing

@testable import PurserKit

@Suite struct BalanceModelTests {
    private func step(_ model: BalanceModel, _ day: String) throws -> ChartStep {
        try #require(model.steps.first { $0.place == .day(LedgerDay(day)!) })
    }

    @Test func theSummaryAndTheTilesSayTheReadsFigures() throws {
        let model = try Sample.balance(Sample.warnings())
        #expect(
            model.summary
                == "Balance past 3 months: $4,112.10 on Sep 13, 2026, $3,909.22 today. "
                + "Lowest $1,819.16 on Dec 18, 2026 · $180.84 below your $2,000 minimum. "
                + "In 30 days, $4,219.16 on Jan 12, 2027. "
                + "Falls below your $2,000 minimum on Dec 18, 2026. "
                + "Could dip to $1,700.00 on Dec 18, 2026.")
        #expect(model.tiles.map(\.label) == ["Change, past 3 months", "Lowest", "In 30 days"])
        #expect(model.tiles.map(\.value) == ["-$202.88", "$1,819.16", "$4,219.16"])
        #expect(model.tiles.map(\.tone) == [.negative, .negative, .plain])
        #expect(model.tiles[0].detail == "-4.9% · the forecast is not counted")
        #expect(model.tiles[2].detail == "Jan 12, 2027 · forecast")
    }

    @Test func aHistoryAloneSaysWhereItEnds() throws {
        let model = try Sample.balance("balance-brokerage")
        #expect(
            model.summary
                == "Balance past 3 months: $17,648.00 on Sep 26, 2026 to $18,269.20 on "
                + "Dec 26, 2026. Lowest $17,473.60 on Oct 24, 2026.")
        #expect(model.titleDetail == "Cash and holdings")
    }

    @Test func todayIsOneStepAndIsReadFirst() throws {
        let model = try Sample.balance()
        #expect(model.steps.count == model.read.points.count - 1)
        #expect(Set(model.steps.map(\.place)).count == model.steps.count)
        let today = model.steps[model.firstStep]
        #expect(today.place == .day(LedgerDay("2026-12-26")!))
        #expect(today.card.badge == "Forecast")
        #expect(today.opens == .day(LedgerDay("2026-12-26")!))
    }

    /// Today opens at one balance and ends at another, after what is due today.
    @Test func todaysDotIsWhereTheHistoryEnds() throws {
        let text = try #require(String(bytes: Sample.warnings(), encoding: .utf8))
        let due = text.replacing(
            #""3909.2200","forecast":true"#, with: #""3000.0000","forecast":true"#)
        #expect(due != text)
        let model = try Sample.balance(Data(due.utf8))
        let dot = try #require(model.marks.first { $0.kind == .today })
        #expect(dot.value == Money("3909.2200"))
        #expect(model.steps[model.firstStep].value == Money("3000.0000"))
        #expect(model.steps[model.firstStep].card.rows.first?.value == "$3,000.00")
    }

    /// The lowest is what today opened with, and the step reads what it ends with.
    @Test func onlyTheLowestPointIsCalledTheLowest() throws {
        let text = try #require(String(bytes: Sample.warnings(), encoding: .utf8))
        let opening = text.replacing(
            #""date":"2026-12-18","value":"1819.1600","index":3"#,
            with: #""date":"2026-12-13","value":"3909.2200","index":1"#)
        #expect(opening != text)
        let model = try Sample.balance(Data(opening.utf8))
        #expect(model.steps.allSatisfy { !$0.card.notes.contains("Lowest on the chart") })
        let lowest = try step(Sample.balance(Sample.warnings()), "2026-12-18")
        #expect(lowest.card.notes.contains("Lowest on the chart"))
    }

    @Test func anOwedChartSaysMostOwedAndTheLimit() throws {
        let model = try Sample.balance(Sample.warnings(owed: true, limit: "1500"))
        #expect(model.title == "Amount owed")
        #expect(model.summary.contains("Most owed $1,819.16"))
        #expect(model.notes.first?.text == "Goes over your $1,500 limit on Dec 18, 2026.")
        #expect(model.references.map(\.label) == ["Limit $1,500"])
        // Owing less is good news.
        #expect(model.tiles[0].tone == .positive && model.tiles[0].value == "-$202.88 owed")
        // What is over a limit is not shaded: only the estimate's range is.
        #expect(model.bands.map(\.tone) == [.accent])
    }

    @Test func aScheduledDaysCardNamesEachPayeeWithItsDescriptionAndAmount() throws {
        let card = try step(Sample.balance(Sample.warnings()), "2026-12-18").card
        #expect(card.title == "Dec 18, 2026" && card.badge == "Forecast")
        #expect(card.rows.map(\.label) == ["Balance after", "Could be"])
        #expect(card.rows.map(\.value) == ["$1,819.16", "$1,700.00 to $1,900.00"])
        #expect(card.events.count == 5)
        #expect(card.events[0].label == "Example Power")
        #expect(card.events[0].detail == "Bill 1 · 3-payment average")
        #expect(card.events[0].value == "≈ \u{2212}$10.00")
        #expect(card.events[1].detail == "Bill 2 · overdue")
        #expect(card.events[1].value == "\u{2212}$20.00")
        #expect(card.notes == ["Lowest on the chart", "+1 more"])
        #expect(card.spoken.contains("Example Power, Bill 2 · overdue, minus $20.00"))
        // A transfer has no payee: its description names it.
        let transfer = try step(Sample.balance(Sample.warnings()), "2027-01-01").card.events
        #expect(transfer.map(\.label) == ["To savings"] && transfer[0].detail == nil)
        #expect(transfer[0].value == "+$2,400.00" && transfer[0].tone == .positive)
    }

    @Test func onlyAForecastMarksScheduledDaysAndOnlyADayWithACardPins() throws {
        let model = try Sample.balance()
        let scheduled = model.steps.filter(\.isScheduled)
        #expect(
            scheduled.map(\.card.title) == [
                "Dec 30, 2026", "Jan 1, 2027", "Jan 2, 2027", "Jan 5, 2027", "Jan 15, 2027",
                "Jan 19, 2027", "Jan 22, 2027",
            ])
        #expect(scheduled.allSatisfy { $0.pins })
        // The lowest day pins too, with nothing on it.
        #expect(try step(model, "2026-10-12").pins)
        #expect(!model.steps[model.firstStep].pins)
        #expect(
            try !Sample.balance("balance-brokerage").steps.contains { $0.pins || $0.isScheduled })
    }

    @Test func theLegendNamesOnlyWhatIsDrawn() throws {
        let checking = try Sample.balance().legend
        #expect(checking.map(\.label) == ["Balance", "Forecast · 14 scheduled"])
        #expect(checking[1].hint == "What your 14 scheduled transactions do to the balance.")
        let card = try Sample.balance("balance-card").legend
        #expect(card.map(\.label) == ["Amount owed", "Forecast · 2 scheduled"])
        #expect(
            try Sample.balance(Sample.warnings()).legend.map(\.label)
                == ["Balance", "Forecast · 7 scheduled", "Estimate range"])
        #expect(
            try Sample.balance("balance-brokerage").legend.map(\.label)
                == ["Value", "Starting value plus money added"])
    }

    @Test func whatIsDrawn() throws {
        let model = try Sample.balance(Sample.warnings())
        #expect(model.series.map(\.id) == ["history", "forecast"])
        #expect(model.series[1].points.first == model.series[0].points.last)
        #expect(model.bands.map(\.tone) == [.accent, .negative])
        #expect(model.bands[1].slices.map(\.low.string).contains("1819.1600"))
        #expect(model.bands[1].slices.allSatisfy { $0.high == Money("2000") })
        #expect(model.references.map(\.label) == ["Minimum $2,000"])
        #expect(
            model.marks.compactMap(\.label) == ["Lowest $1,819.16 · Dec 18", "Today"])
        #expect(model.marks.count { $0.kind == .scheduled } == 2)
        #expect(model.ranges == ["1m", "3m", "all"])
    }

    @Test func aBrokerageAccountShowsWhatWasPutInAndItsGain() throws {
        let model = try Sample.balance("balance-brokerage")
        #expect(model.series.map(\.id) == ["put-in", "history"])
        let bracket = try #require(model.bracket)
        #expect(bracket.label == "+$621 gain" && bracket.tone == .positive)
        #expect(bracket.from == Money("17648") && bracket.to == Money("18269.20"))
        let card = try #require(model.steps.last).card
        #expect(card.rows.map(\.label) == ["Value", "Starting value plus money added", "Gain"])
        #expect(card.rows.map(\.value) == ["$18,269.20", "$17,648.00", "+$621.20"])
    }

    @Test func nothingToDrawSaysWhy() throws {
        var json = try #require(
            try JSONSerialization.jsonObject(with: Sample.warnings()) as? [String: Any])
        json["first_activity"] = NSNull()
        let model = try Sample.balance(JSONSerialization.data(withJSONObject: json))
        #expect(model.emptyReason == "No balance history yet.")
        #expect(model.series.isEmpty && model.legend.isEmpty && model.tiles.isEmpty)
    }

    @Test func aFlatForecastSaysSo() throws {
        var json = try #require(
            try JSONSerialization.jsonObject(with: Sample.warnings()) as? [String: Any])
        json["footnote"] = ["scheduled_count": 0, "flat": true, "banded": false]
        let model = try Sample.balance(JSONSerialization.data(withJSONObject: json))
        #expect(model.legend.map(\.label) == ["Balance", "No scheduled transactions"])
        json["footnote"] = ["scheduled_count": 1, "flat": false, "banded": false]
        let one = try Sample.balance(JSONSerialization.data(withJSONObject: json))
        #expect(one.legend[1].hint == "What your 1 scheduled transaction does to the balance.")
    }
}
