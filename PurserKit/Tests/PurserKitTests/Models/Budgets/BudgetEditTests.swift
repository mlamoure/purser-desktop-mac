import Foundation
import Testing

@testable import PurserKit

/// From when a change counts, what is sent for it, and which changes can be taken back.
@Suite struct BudgetEditTests {
    private typealias Samples = BudgetsSamples
    private let day = Samples.day
    private let money = Samples.money

    // MARK: The period

    @Test func aYearShowsWhatCountedInJanuaryNotInDecember() {
        let line = Samples.target([
            ("2025-02-01", .monthly, "45"), ("2025-03-01", .monthly, "75"),
            ("2025-12-01", .monthly, "80"),
        ])
        #expect(Samples.view().shown(line).amount == money("75"))
        #expect(Samples.view(.year).shown(line).amount == money("45"))
        #expect(Samples.view(.year, from: .start).shown(line).amount == money("80"))
    }

    @Test func aChangeCountsFromThePeriodAndNotBeforeTheStart() {
        #expect(Samples.view().effective(.monthly) == day("2025-03-01"))
        #expect(Samples.view().effective(.yearly) == day("2025-01-01"))
        #expect(Samples.view(.year).effective(.monthly) == day("2025-02-01"))
        #expect(Samples.view(month: "2026-12-01").effective(.monthly) == nil)
        #expect(Samples.view(month: "2026-12-01").effective(.yearly) == nil)
        #expect(Samples.view(.year, month: "2026-03-01").effective(.monthly) == nil)
        #expect(Samples.view(from: .start).effective(.monthly) == day("2025-02-01"))
        #expect(Samples.view(from: .start).effective(.yearly) == day("2025-01-01"))
    }

    @Test func aPeriodMovesByAMonthOrAYear() {
        #expect(Samples.view(month: "2026-12-01").moved(by: 1) == day("2027-01-01"))
        #expect(Samples.view(month: "2026-01-01").moved(by: -1) == day("2025-12-01"))
        #expect(Samples.view(.year, month: "2026-05-01").moved(by: -1) == day("2025-05-01"))
        #expect(Samples.view(.year, month: "9999-05-01").moved(by: 1) == nil)
        #expect(Samples.view(month: "0001-01-01").moved(by: -1) == nil)
        #expect(Samples.view().period == "2025-03")
        #expect(Samples.view(.year).period == "2025")
    }

    @Test func aLineThatEndedIsChangedOnlyWhereItCounted() {
        let line = Samples.target(
            [("2025-02-01", .monthly, "45"), ("2026-06-01", .monthly, nil)], ended: true)
        #expect(Samples.view().canEdit(line))
        #expect(!Samples.view(month: "2026-12-01").canEdit(line))
        #expect(!Samples.view(from: .start).canEdit(line))
    }

    // MARK: What is sent

    @Test func theCurrentPeriodIsLeftToTheServer() {
        let line = Samples.target([("2025-02-01", .monthly, "45")])
        let edit = BudgetEdit(line, amount: money("50.00"), in: Samples.view(month: "2026-12-01"))
        #expect(
            edit.entries.map(\.json) == [
                ["category": "expenses.food", "amount": "50.00", "remove": false]
            ])
    }

    @Test func restatingStopsAtAPeriodChangeAndKeepsLaterEdits() {
        let line = Samples.target(
            [
                ("2025-01-01", .yearly, "3000"), ("2027-01-01", .monthly, "123"),
                ("2027-04-01", .monthly, "100"), ("2028-01-01", .monthly, "99"),
            ], now: "2027-04-01")
        let view = Samples.view(from: .start)
        let edit = BudgetEdit(line, amount: money("100.05"), in: view)
        #expect(edit.entries.map(\.from) == [day("2027-01-01"), day("2027-04-01")])
        #expect(edit.entries.map(\.amount) == [money("100.05"), money("100.05")])
        #expect(edit.entries[0].json["month_amounts"] == nil)
        #expect(edit.entries[0].json["period"] == "monthly")
        let cleared = BudgetEdit(line, amount: money("0"), months: .set(nil), in: view)
        #expect(cleared.entries[1].json["month_amounts"] == .null)
    }

    @Test func restatingAlsoCoversTheMonthsBeforeTheFirstVersion() {
        let months: [Money?] = [money("90.00")] + Array(repeating: nil, count: 11)
        let line = Samples.target([("2025-06-01", .monthly, "60")], months: months)
        let edit = BudgetEdit(line, amount: money("70"), in: Samples.view(from: .start))
        #expect(edit.entries.map(\.from) == [day("2025-02-01"), day("2025-06-01")])
        // The new first version starts with the seasonal amounts that were there.
        #expect(edit.entries[0].months == .set(months))
        #expect(edit.entries[1].months == .keep)
    }

    @Test func aYearlyLineHasNoSeasonalAmounts() {
        let line = Samples.target([("2025-01-01", .yearly, "900")])
        let edit = BudgetEdit(
            line, amount: money("950"), months: .set(nil), in: Samples.view(from: .start))
        #expect(edit.entries.map(\.json["month_amounts"]) == [nil])
        #expect(edit.entries.map(\.from) == [day("2025-01-01")])
    }

    @Test func anAmountThatIsThereAlreadyChangesNothing() {
        let line = Samples.target([
            ("2025-02-01", .monthly, "45"), ("2025-06-01", .monthly, "60"),
        ])
        func changesNothing(_ amount: String, _ view: BudgetView) -> Bool {
            BudgetEdit(line, amount: money(amount), in: view).changesNothing(of: line, in: view)
        }
        #expect(changesNothing("45.00", Samples.view()))
        #expect(!changesNothing("46", Samples.view()))
        // From the start on it also replaces the amount of June.
        #expect(!changesNothing("45", Samples.view(from: .start)))
        let view = Samples.view()
        let seasonal = BudgetEdit(
            line, amount: money("45"),
            months: .set([money("1")] + Array(repeating: nil, count: 11)),
            in: view)
        #expect(!seasonal.changesNothing(of: line, in: view))
    }

    @Test func theCurrentPeriodIsDatedAsTheServerDatesIt() {
        func changesNothing(_ line: BudgetTarget, _ amount: String, _ view: BudgetView) -> Bool {
            BudgetEdit(line, amount: money(amount), in: view).changesNothing(of: line, in: view)
        }
        let now = Samples.view(month: "2026-12-01")
        let monthly = Samples.target([
            ("2025-02-01", .monthly, "45"), ("2026-12-01", .monthly, "60"),
        ])
        // Its own amount from that day on is no change; the one from before is.
        #expect(changesNothing(monthly, "60", now) && !changesNothing(monthly, "45", now))
        let yearly = Samples.target([
            ("2025-01-01", .yearly, "800"), ("2026-01-01", .yearly, "900"),
        ])
        #expect(changesNothing(yearly, "900", now) && !changesNothing(yearly, "800", now))
        // One that has yet to start changes on its own first day.
        let later = Samples.target([("2027-05-01", .monthly, "45")])
        #expect(changesNothing(later, "45", now) && !changesNothing(later, "46", now))
    }

    // MARK: Removing

    @Test func aRemovalSaysWhenItCounts() {
        let monthly = Samples.target([("2025-02-01", .monthly, "45")])
        let yearly = Samples.target([("2025-01-01", .yearly, "900")])
        func removal(
            _ line: BudgetTarget, _ view: BudgetView, nextYear: Bool = false
        ) -> (JSONValue, String) {
            let removal = BudgetRemoval(line, nextYear: nextYear, in: view, values: Samples.values)
            let question = removal.question("Food")
            return (removal.entry.json, "\(question.title) \(question.detail)")
        }
        let now = Samples.view(month: "2026-12-01")
        var (entry, words) = removal(monthly, now)
        #expect(entry == ["category": "expenses.food", "remove": true])
        #expect(
            words == "Remove Food from this budget from December 2026 on? Earlier months keep it.")

        (entry, words) = removal(yearly, Samples.view())
        #expect(entry["effective_from"] == "2025-01-01")
        #expect(
            words == "Remove Food from this budget from 2025 on? Its 2025 target goes too; "
                + "earlier years keep theirs.")

        (entry, words) = removal(yearly, Samples.view(), nextYear: true)
        #expect(entry["effective_from"] == "2026-01-01")
        #expect(words == "Remove Food from this budget from 2026 on? It keeps its 2025 target.")
        #expect(removal(yearly, now, nextYear: true).0["effective_from"] == "2027-01-01")

        (entry, words) = removal(monthly, Samples.view(from: .start))
        #expect(entry["effective_from"] == "2025-02-01")
        #expect(words == "Remove Food from this budget? It goes from every month.")

        #expect(Samples.view().removalYear(yearly) == 2025)
        #expect(now.removalYear(yearly) == 2026)
        #expect(now.removalYear(monthly) == nil)
        #expect(Samples.view(from: .start).removalYear(yearly) == nil)
    }
}
