import Foundation
import Testing

@testable import PurserKit

/// What a row that glows says of its change, in each kind of list.
@MainActor @Suite struct GlowWordsTests {
    /// The glow of `new` after `old`, as an agent's change where `agent` has its name.
    private func glow<Row: Identifiable & Sendable>(
        _ old: Row, _ new: Row, by agent: String? = nil
    ) throws -> Glow<Row> where Row.ID == String {
        let glow = RowGlow<Row>()
        glow.apply(
            old: [old], new: [new],
            notice: ChangeNotice(rows: [.init(type: "row", id: new.id)], agentName: agent)
        ) { _, _ in true }
        return try #require(glow.state(of: new.id))
    }

    @Test func aRegistersRowSaysItsOldCells() throws {
        let old = try sampleRow(["memo": "beans"])
        let new = try sampleRow([
            "date": "2026-12-11", "amount": "-6.0000", "category_path": "expenses.taxes",
            "memo": nil, "balance": "1198.5000",
        ])
        let context = sampleContext()
        let words = try glow(old, new, by: "Robin").words(now: new, in: context, withBalance: true)
        #expect(words == "Robin · was Dec 10, 2026, beans, Dining, -$4.50, $1,200.00")
        // Without a balance column its change is not said.
        let moved = try sampleRow(["balance": "1.0000"])
        #expect(
            try glow(sampleRow(), moved).words(now: moved, in: context, withBalance: false) == nil)
        // Named by an agent's notice, with nothing new to show.
        let same = try sampleRow()
        #expect(
            try glow(same, same, by: "Robin").words(now: same, in: context, withBalance: true)
                == "Robin")
    }

    @Test func aRowOfTheOverviewSaysItsOldWords() throws {
        func row(_ changes: [String: JSONValue], estimated: Set<String> = []) throws -> OverviewRow
        {
            OverviewRow(
                try transaction(changes), names: sampleContext().names, accounts: [:],
                estimated: estimated)
        }
        let old = try row(["date": "2026-12-10", "amount": "-4.50", "schedule_id": "s1"])
        let new = try row(["date": "2026-12-12", "amount": "-5.00", "schedule_id": "s1"])
        #expect(
            try glow(old, new).words(now: new, sampleValues, .monthAndDay)
                == "was Dec 10, -$4.50")
        // The schedules are read after the rows: an amount that turns out an estimate is the same.
        let known = try row(
            ["date": "2026-12-12", "amount": "-5.00", "schedule_id": "s1"], estimated: ["s1"])
        #expect(known.isEstimate && !known.differs(from: new) && old.differs(from: new))
        #expect(try glow(new, known).words(now: known, sampleValues, .monthAndDay) == nil)
    }

    @Test func anAccountSaysItsOldNameBadgesAndBalance() throws {
        let old = Samples.account("a", "Rainy Day", "savings", "10.0000", hidden: true)
        let new = Samples.account("a", "Savings", "savings", "12.0000", closed: true)
        #expect(
            try glow(old, new).words(now: new, Samples.values) == "was Rainy Day, hidden, $10.00")
    }

    @Test func anAccountsPageSaysItsOldTitleAndBalanceApart() throws {
        func change(_ old: RegisterAccount, _ new: RegisterAccount) throws -> AccountChange {
            AccountChange(try glow(old, new, by: "Robin"), now: new, sampleValues, today: nil)
        }
        let old = try sampleAccount("checking")
        let paid = try sampleAccount("checking", ["balance": "900.0000"])
        #expect(AccountChange.differs(old, paid, sampleValues, today: nil))
        #expect(!AccountChange.differs(old, old, sampleValues, today: nil))
        #expect(try change(old, paid).balance == "Robin · was $950.00")
        #expect(try change(old, paid).title == "Robin")
        let renamed = try sampleAccount("checking", ["name": "Bills"])
        #expect(try change(old, renamed).title == "Robin · was Everyday Checking")
        #expect(try change(old, renamed).balance == nil)
    }

    @Test func aHoldingsPageSaysWhatWasHeldAndWhatALotWasCalled() throws {
        let old = HeldFigures(
            id: "one", shares: "60", value: "$600.00", costBasis: "$500.00", plan: "Payroll")
        let new = HeldFigures(
            id: "one", shares: "60", value: "$610.00", costBasis: "$510.00", plan: nil)
        #expect(
            try glow(old, new, by: "Robin").words(now: new)
                == "Robin · was $600.00, $500.00 cost, Payroll")
        // What had no value before has nothing to say.
        let unknown = HeldFigures(id: "one", shares: "60", value: nil, costBasis: nil)
        #expect(try glow(unknown, new).words(now: new) == nil)
    }

    @Test func aHoldingSaysWhatWasHeldAndItsWorth() throws {
        func row(_ shares: String, _ value: String, _ cost: String) -> HoldingsRow {
            var row = HoldingsRow(id: "one", kind: .holding, name: "EXTM")
            let cells = HoldingCells(currency: "USD", benchmark: nil, values: sampleValues)
            row.cells = [
                .shares: HoldingCell(shares, exact: shares), .value: cells.money(value),
                .costBasis: cells.money(cost),
            ]
            return row
        }
        let (old, new) = (row("60", "600.00", "500.00"), row("61", "610.00", "500.00"))
        #expect(new.differs(from: old) && !old.differs(from: old))
        #expect(try glow(old, new, by: "Robin").words(now: new) == "Robin · was 60 shares, $600.00")
    }
}
