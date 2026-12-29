import Foundation
import Testing

@testable import PurserKit

/// What a typed row sends. Ported from the Linux client's `register/forms.rs`.
struct RowDraftTests {
    private let checking = FedAccount(
        path: "assets.checking", name: "Everyday Checking", type: "checking", hasFeed: true)
    private let savings = FedAccount(
        path: "assets.savings", name: "Rainy Day Savings", type: "savings", hasFeed: true)
    private let cash = FedAccount(path: "assets.cash", name: "Cash", type: "cash", hasFeed: false)
    private let loan = FedAccount(
        path: "liabilities.loan", name: "Car Loan", type: "loan", hasFeed: true)
    private let today = LedgerDay("2026-12-13")!

    private func new(
        _ category: String, _ amount: String, on day: String = "2026-12-13",
        other: FedAccount? = nil, account: FedAccount? = nil
    ) -> NewRow {
        NewRow(
            account: account ?? checking,
            fields: RowFields(
                date: LedgerDay(day)!, payee: "  Contoso Coffee ", category: category,
                amount: Money(amount), memo: " "), other: other, today: today)
    }

    @Test func aManualTransactionSendsItsSignAndTrimsItsPayee() throws {
        let request = try new("expenses.dining", "-12.50").request(testValues)
        #expect(request.method == "POST" && request.path == "/transactions")
        #expect(
            request.sent == [
                "account": "assets.checking", "category": "expenses.dining", "amount": "-12.50",
                "date": "2026-12-13", "status": "pending", "payee": "Contoso Coffee",
            ])
    }

    @Test func theDirectionGivesTheSign() {
        for text in ["38.40", "-38.40"] {
            #expect(MoneyDirection.out.signed(Money(text)!).string == "-38.40")
            #expect(MoneyDirection.in.signed(Money(text)!).string == "38.40")
        }
        #expect(MoneyDirection(of: nil) == .out && MoneyDirection(of: Money("-1")) == .out)
        #expect(MoneyDirection(of: Money("1")) == .in)
        #expect(MoneyDirection.allCases.map(\.title) == ["Money Out", "Money In"])
    }

    @Test func aRowDatedAheadIsExpected() throws {
        let row = new("expenses.dining", "-12.50", on: "2026-12-14")
        #expect(row.isAhead)
        #expect(try row.request(testValues).sent["status"] == "expected")
    }

    @Test(arguments: [
        ("-40.00", "assets.checking", "assets.savings"),
        ("40.00", "assets.savings", "assets.checking"),
    ])
    func aTransferGoesTheWayItsSignSays(amount: String, from: String, to: String) throws {
        let request = try new("[assets.savings]", amount, other: savings).request(testValues)
        #expect(request.path == "/transactions/transfer")
        #expect(request.sent["from_account"] == .string(from))
        #expect(request.sent["to_account"] == .string(to))
        #expect(request.sent["amount"] == "40.00")
    }

    @Test func aTransferIsCountedAsItsBanksAllow() throws {
        func status(_ account: FedAccount, _ other: FedAccount) throws -> JSONValue? {
            try new("[\(other.path)]", "-40.00", other: other, account: account).request(testValues)
                .sent["status"]
        }
        #expect(try status(checking, savings) == "expected")
        #expect(try status(checking, cash) == "pending")
        #expect(try status(cash, checking) == "pending")
        let tin = FedAccount(path: "assets.tin", name: "Tin", type: "cash", hasFeed: false)
        #expect(try status(cash, tin) == "posted")
        // A loan follows the balance its bank reports: no row comes for its side.
        #expect(try status(checking, loan) == "pending")
        #expect(try status(loan, cash) == "posted")
    }

    @Test func aRowSaysHowItWillCount() {
        #expect(EntryMode(checking).hint(isTransfer: false).hasSuffix("takes the entry’s place."))
        #expect(
            EntryMode(cash).hint(isTransfer: false)
                == "The manual transaction counts from its date.")
        #expect(
            EntryMode(checking, other: loan).hint(isTransfer: true)
                .hasPrefix("Only Everyday Checking's bank sends a transaction"))
        #expect(
            EntryMode(cash, other: checking).hint(isTransfer: true)
                .hasPrefix("Only Everyday Checking's bank sends a transaction"))
        #expect(
            EntryMode(cash, other: cash).hint(isTransfer: true)
                .hasPrefix("Neither account's bank"))
    }

    @Test func whatIsMissingIsSaidAtItsField() {
        func field(_ row: NewRow) -> RowProblem.Field? {
            do {
                _ = try row.request(testValues)
                return nil
            } catch { return error.field }
        }
        #expect(field(new("", "-1.00")) == .category)
        #expect(field(new("expenses.dining", "")) == .amount)
        #expect(field(new("expenses.dining", "0.00")) == .amount)
        #expect(field(new("expenses.dining", "-1.23456")) == .amount)
        #expect(field(new("expenses.dining", "-0.0001")) == nil)
        #expect(field(new("[assets.savings]", "-1.00")) == .category)
    }

    @Test func anEditSendsOnlyWhatChanged() throws {
        var edit = RowEdit(try sampleRow(["memo": "Beans"]))
        #expect(try edit.changes(account: "assets.checking", testValues) == nil)
        edit.fields.payee = "Contoso Coffee "
        #expect(try edit.changes(account: "assets.checking", testValues) == nil)
        edit.fields.payee = "Fourth Coffee"
        #expect(
            try edit.changes(account: "assets.checking", testValues) == ["payee": "Fourth Coffee"])
        edit.fields.amount = Money("-5.25")
        edit.fields.memo = ""
        #expect(
            try edit.changes(account: "assets.checking", testValues) == [
                "payee": "Fourth Coffee", "amount": "-5.25", "account": "assets.checking",
                "memo": "",
            ])
    }

    @Test func theSameAmountWrittenOtherwiseIsNoChange() throws {
        var edit = RowEdit(try sampleRow())
        edit.fields.amount = Money("-4.50")
        #expect(try edit.changes(account: "assets.checking", testValues) == nil)
    }

    @Test func anEmptyAmountIsRefusedAndNotLeftOut() throws {
        var edit = RowEdit(try sampleRow())
        edit.fields.amount = nil
        #expect(throws: RowProblem.amount(testValues)) {
            try edit.changes(account: "assets.checking", testValues)
        }
        #expect(throws: RowProblem.amount(testValues)) {
            try edit.correction(account: "assets.checking", testValues)
        }
    }

    @Test func aCorrectionNeverHasTheMemo() throws {
        var edit = RowEdit(try sampleRow())
        edit.fields.memo = "Beans"
        #expect(try edit.correction(account: "assets.checking", testValues) == nil)
        edit.fields.amount = Money("-4.5001")
        edit.fields.category = "[assets.savings]"
        #expect(
            try edit.correction(account: "assets.checking", testValues) == [
                "amount": "-4.5001", "category": "[assets.savings]", "account": "assets.checking",
            ])
    }

    @Test func whatIsSavedIsNotSentAgain() throws {
        var edit = RowEdit(try sampleRow())
        edit.fields.payee = "Fourth Coffee"
        edit.fields.category = "[assets.savings]"
        edit.savedFields()
        #expect(try edit.changes(account: "assets.checking", testValues) == nil)
        #expect(edit.changesCategory)
        edit.savedCategory()
        #expect(!edit.changesCategory)
    }

    @Test func sumsAreExact() {
        let parts = ["0.1", "0.2", "-0.3", "1234567890123456.0001"].map { Money($0)! }
        #expect(Money.sum(parts) == Money("1234567890123456.0001"))
        #expect(Money.sum([Money]())?.isZero == true)
    }

    @Test func theExamplesAreWrittenAsTheRegionDoes() {
        let german = values("de_DE")
        #expect(
            RowProblem.amount(german).sentence
                == "Enter an amount such as -25,00. Negative is money out.")
        #expect(
            RowProblem.newAmount(german).sentence
                == "Enter an amount such as 25,00, without a sign.")
        #expect(RowProblem.amount(testValues).sentence.contains(" -25.00. "))
    }
}
