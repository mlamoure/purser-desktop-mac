import Foundation
import Testing

@testable import PurserKit

@Suite struct ChartReadingTests {
    private func title(_ reading: ChartReading) -> String? { reading.step?.card.title }

    @Test func theFirstMoveStartsAtToday() throws {
        var reading = ChartReading(try Sample.balance())
        #expect(reading.step == nil && reading.stepOrFirst?.card.title == "Dec 26, 2026")
        reading.move(.by(1))
        #expect(title(reading) == "Dec 27, 2026")
        reading.move(.by(-2))
        #expect(title(reading) == "Dec 25, 2026")
        reading.move(.first)
        reading.move(.by(-1))
        #expect(title(reading) == "Oct 1, 2026")
        reading.move(.last)
        reading.move(.by(7))
        #expect(title(reading) == "Jan 25, 2027")
    }

    @Test func scheduledDaysAreOneMoveApart() throws {
        var reading = ChartReading(try Sample.balance())
        reading.move(.nextScheduled)
        #expect(title(reading) == "Dec 30, 2026")
        reading.move(.nextScheduled)
        #expect(title(reading) == "Jan 1, 2027")
        reading.move(.previousScheduled)
        reading.move(.previousScheduled)
        #expect(title(reading) == "Dec 30, 2026")
        var plain = ChartReading(try Sample.balance("balance-brokerage"))
        plain.move(.nextScheduled)
        #expect(plain.step == nil)
    }

    @Test func aDayWithACardStaysUntilItIsClosed() throws {
        let model = try Sample.balance()
        let xs = model.steps.map { Double($0.place.x) * 4 }
        var reading = ChartReading(model)
        let scheduled = try #require(model.steps.firstIndex { $0.isScheduled })
        // Eight points away, it still reads the scheduled day.
        reading.point(at: xs[scheduled] - 8, xs)
        #expect(reading.index == scheduled)
        var opened = reading.open()
        #expect(opened == .day(LedgerDay("2026-12-30")!))
        #expect(reading.isPinned)
        reading.point(at: xs[0], xs)
        reading.point(at: nil, xs)
        #expect(reading.index == scheduled)
        let closed = reading.close()
        #expect(closed && reading.step == nil && !reading.isPinned)
        let nothingLeft = reading.close()
        #expect(!nothingLeft)
        // A day with only its balance opens, and does not stay.
        reading.point(at: xs[0], xs)
        opened = reading.open()
        #expect(opened == .day(LedgerDay("2026-10-01")!) && !reading.isPinned)
        reading.point(at: nil, xs)
        #expect(reading.step == nil)
    }

    @Test func movingOnLetsGoOfTheCard() throws {
        var reading = ChartReading(try Sample.balance())
        reading.move(.nextScheduled)
        _ = reading.open()
        #expect(reading.isPinned)
        reading.move(.by(1))
        #expect(!reading.isPinned)
    }

    @Test func anotherAnswerKeepsTheSameDay() throws {
        var reading = ChartReading(try Sample.balance())
        reading.move(.by(-1))
        reading.show(try Sample.balance("balance-card"))
        #expect(title(reading) == "Dec 25, 2026")
        reading.show(
            SpendingModel(try Sample.read(try Sample.json("spending")), values: Sample.values))
        #expect(reading.step == nil)
    }

    @Test func aBarThatOpensNothing() throws {
        var reading = ChartReading(
            SpendingModel(try Sample.read(try Sample.json("spending")), values: Sample.values))
        reading.move(.last)
        #expect(title(reading) == "Everything else")
        let opened = reading.open()
        #expect(opened == nil)
    }
}
