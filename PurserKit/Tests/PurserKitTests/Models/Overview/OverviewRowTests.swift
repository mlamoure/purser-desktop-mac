import Foundation
import PurserAPI
import Testing

@testable import PurserKit

@Suite struct OverviewRowTests {
    private let names = PathNames([
        (path: "assets.checking", name: "Everyday Checking"),
        (path: "assets.savings", name: "Rainy Day Savings"),
        (path: "expenses.food.groceries", name: "Groceries"),
    ])

    private func row(
        _ changes: [String: JSONValue], estimated: Set<String> = []
    ) throws -> OverviewRow {
        OverviewRow(try transaction(changes), names: names, accounts: [:], estimated: estimated)
    }

    @Test func aTransferReadsFromItsOutgoingSide() throws {
        let saving: [String: JSONValue] = [
            "amount": "250.00", "is_transfer": true, "transfer_account_path": "assets.savings",
            "category_path": nil, "payee": "Monthly saving", "memo": "rent pot",
        ]
        let out = try row(saving)
        #expect(out.name == "Transfer to Rainy Day Savings" && out.category == "Transfer")
        #expect(out.amount == Money("-250") && out.amountText(american) == "-$250.00")
        #expect(out.detail == "Monthly saving · rent pot")
        // On a split's own account the server's sign stands.
        let part = try row(
            saving.merging(["split_account_path": "assets.checking"]) { $1 })
        #expect(part.name == "Transfer from Rainy Day Savings")
        #expect(part.amountText(american) == "+$250.00")
    }

    @Test func aTransfersDetailRepeatsNothing() {
        let name = "Transfer to Rainy Day Savings"
        #expect(
            OverviewRow.detail(payee: "transfer to rainy day savings", memo: nil, under: name)
                == nil)
        #expect(
            OverviewRow.detail(payee: "Monthly saving", memo: " monthly saving ", under: name)
                == "Monthly saving")
        #expect(OverviewRow.detail(payee: "", memo: "rent pot", under: name) == "rent pot")
    }

    @Test func aSplitIsNamedByItsMainLine() throws {
        let split = try row([
            "amount": "-100.00", "split_lines": 3, "payee": "Tailspin Market",
            "account_path": "assets.checking",
            "split_brief": [
                ["target": "expenses.home", "amount": "-20.00", "unbacked": false],
                ["target": "expenses.food.groceries", "amount": "-70.00", "unbacked": false],
                ["target": "[assets.savings]", "amount": "-10.00", "unbacked": true],
            ],
        ])
        #expect(split.name == "Tailspin Market" && split.category == "Groceries +2")
        #expect(
            split.splitText(american)
                == "Home -$20.00; Groceries -$70.00; "
                + "To Rainy Day Savings -$10.00 (waiting for its bank transaction)")
        // A line that runs against the row is not the main one, however large.
        let refunded = try row([
            "amount": "-5.00", "split_lines": 2,
            "split_brief": [
                ["target": "income.refund", "amount": "50.00"],
                ["target": "expenses.food.groceries", "amount": "-55.00"],
            ],
        ])
        #expect(refunded.category == "Groceries +1")
        #expect(try row(["split_lines": 4, "split_brief": []]).category == "Split (4)")
    }

    @Test func amountsShowTheirDirectionAndEstimatesTheirMark() throws {
        #expect(try row(["amount": "-95.00"]).amountText(american) == "-$95.00")
        #expect(try row(["amount": "3100"]).amountText(american) == "+$3,100.00")
        #expect(try row(["amount": "0"]).amountText(american) == "$0.00")
        #expect(try row(["amount": nil]).amountText(american) == "—")
        let bill = try row(["amount": "-95.00", "schedule_id": "s"], estimated: ["s"])
        #expect(bill.isEstimate && bill.amountText(american) == "≈ −$95.00")
        #expect(try !row(["schedule_id": "s"], estimated: ["other"]).isEstimate)
    }

    @Test func aRowIsReadAloudWhole() throws {
        let row = try row([
            "date": "2026-12-13", "payee": "Northwind Grocers", "amount": "-96.42",
            "category_path": "expenses.food.groceries", "account_path": "assets.checking",
            "status": "pending", "needs_review": true,
        ])
        #expect(
            row.spoken(american, withCategory: true)
                == "December 13, 2026, Northwind Grocers, Groceries, Everyday Checking, "
                + "minus $96.42, needs review, pending")
        #expect(row.marks == ["Needs review", "Pending"])
    }

    @Test func aScheduledRowNamesItsSchedule() throws {
        let rent: JSONValue = ["id": "s", "name": "Rent", "cadence": "monthly"]
        let planned = try row(["status": "expected", "schedule_id": "s", "schedule": rent])
        #expect(planned.schedule == "Expected from Rent (monthly)")
        #expect(try row(["schedule": rent]).schedule == "Paid Rent (monthly)")
        #expect(try row([:]).schedule == nil)
    }

    @Test func aRowWithoutAPayeeShowsWhatItHas() throws {
        #expect(try row(["payee": "", "description": "CDR 0042"]).name == "CDR 0042")
        #expect(try row(["payee": nil, "description": nil]).name == "—")
    }
}
