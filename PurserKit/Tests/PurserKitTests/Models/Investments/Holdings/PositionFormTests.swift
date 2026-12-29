import Foundation
import Testing

@testable import PurserKit

/// The forms of a position entered in Purser: what they send and what they refuse.
@MainActor @Suite(.serialized) final class PositionFormTests {
    private let session: AppSession
    private let choices: InvestmentChoices
    private let backend = SyntheticBackend(rows: 200, scene: .investments)
    private let ira = HoldingsModelTests.ira
    private let plan = HoldingsModelTests.plan

    init() async throws {
        choices = InvestmentChoices(preferences: MemoryDefaults())
        session = AppSession(household: backend)
        let session = session
        session.start()
        await eventually("the session") { session.today != nil && session.person != nil }
    }

    private func page(_ symbol: String, in account: String) async throws -> HoldingPageModel {
        let model = try #require(
            HoldingPageModel(
                account: account, symbol: symbol, choices: choices, session: session))
        model.start()
        await eventually("the holding") { model.editable != nil && !model.lotRows.isEmpty }
        return model
    }

    private func form(
        _ action: PositionForm.Action, _ symbol: String = "EXIN", in account: String? = nil
    ) async throws -> PositionForm {
        let account = account ?? ira
        let position =
            action == .add ? nil : try await page(symbol, in: account).editable
        return try #require(
            PositionForm(action, account: account, position: position, session: session))
    }

    private func body(_ form: PositionForm) throws -> JSONValue {
        guard case .json(let body) = try form.request().body else { return .null }
        return body
    }

    /// The field a form refuses, or nil when it can be sent.
    private func refused(_ form: PositionForm) -> String? {
        do {
            _ = try form.request()
            return nil
        } catch { return error.field }
    }

    @Test func aNewPositionSendsItsTypeOnlyWhenItIsNotTheKnownOne() async throws {
        let form = try await form(.add)
        #expect(!form.isReady)
        form.symbol = "xyz"
        form.quantity = "2.1"
        #expect(form.isReady)
        #expect(try form.request().path == "/accounts/\(ira)/positions")
        #expect(
            try body(form) == ["symbol": "xyz", "quantity": "2.1", "as_of": "2026-12-26"])
        form.chosenKind = "crypto"
        #expect(try body(form)["kind"] == "crypto")
        form.chosenKind = nil
        form.symbol = "excn"
        await eventually("the known types") { form.kind == "crypto" }
        #expect(try body(form)["kind"] == nil)
        #expect(form.kindNote == "EXCN is already crypto, priced from Coinbase.")
        form.chosenKind = "security"
        #expect(try body(form)["kind"] == "security")
        #expect(form.kindNote?.contains("for every account that holds it") == true)
    }

    @Test func aCountNeverCopiesTheOldBasis() async throws {
        let form = try await form(.setQuantity)
        #expect(form.quantity == "30.5" && form.basisNow.hasPrefix("now "))
        form.quantity = "0"
        #expect(
            try body(form)
                == ["kind": "set_quantity", "occurred_on": "2026-12-26", "quantity": "0"])
        form.costBasis = "10"
        #expect(refused(form) == "costBasis")
        form.quantity = "31"
        #expect(try body(form)["cost_basis"] == "10")
    }

    @Test func aPurchaseKeepsEveryDecimalAndTakesCashOnlyWhenTicked() async throws {
        let form = try await form(.buy)
        form.quantity = "2.1234567890"
        #expect(!form.isReady && refused(form) == "price")
        form.price = "123.0000000001"
        form.fees = "2.3400"
        #expect(
            try body(form) == [
                "kind": "buy", "occurred_on": "2026-12-26", "quantity": "2.1234567890",
                "price": "123.0000000001", "fees": "2.3400", "funded_from": "none",
            ])
        form.isPaidWithCash = true
        #expect(try body(form)["funded_from"] == "cash")
        form.quantity = "1.12345678901"
        #expect(refused(form) == "quantity")
        form.quantity = "0"
        #expect(refused(form) == "quantity")
        form.quantity = "-1"
        #expect(refused(form) == "quantity")
        form.quantity = "one"
        #expect(refused(form) == "quantity")
        form.quantity = "1"
        form.day = try #require(LedgerDay("2026-12-27"))
        #expect(refused(form) == "day")
    }

    @Test func aSplitIsTwoWholeNumbersThatDiffer() async throws {
        let form = try await form(.split)
        #expect(!form.isReady && form.oldShares == "1")
        form.newShares = "2"
        #expect(
            try body(form) == [
                "kind": "split", "occurred_on": "2026-12-26", "split_numerator": 2,
                "split_denominator": 1,
            ])
        for (new, old, field) in [
            ("1.5", "1", "newShares"), ("1", "1", "newShares"), ("0", "1", "newShares"),
            ("1", "0", "oldShares"),
        ] {
            form.newShares = new
            form.oldShares = old
            #expect(refused(form) == field)
        }
        form.newShares = "1"
        form.oldShares = "10"
        form.cashInLieu = "3.20"
        #expect(try body(form)["cash_in_lieu"] == "3.20")
        // Which lots a fraction comes from is asked only where there are lots.
        #expect((try body(form)["lot_method"] != nil) == (form.position?.tracksLots == true))
    }

    @Test func aPurchaseMayBeALotTheBrokerListed() async throws {
        let form = try await form(.buy, "EXTM", in: plan)
        form.quantity = "1"
        form.price = "1"
        #expect(form.position?.tracksLots == true)
        await eventually("the lots") { form.isReady }
        #expect(form.candidates.isEmpty && form.lot == "")
        #expect(try body(form)["link_lot"] == nil)
        form.day = try #require(LedgerDay("2026-10-07"))
        let lots = try await page("EXTM", in: plan).lotRows
        let newest = try #require(lots.dropLast(2).last?.lot)
        #expect(form.candidates.map(\.id) == [newest])
        #expect(try body(form)["link_lot"] == .string(newest))
        #expect(form.candidates.first?.label.hasPrefix("Lot acquired Oct 7, 2026 (") == true)
        form.chosenLot = ""
        #expect(try body(form)["link_lot"] == nil)
    }

    @Test func aPurchaseChangesTheHolding() async throws {
        let page = try await page("EXIN", in: ira)
        let buy = try #require(
            PositionForm(.buy, account: ira, position: page.editable, session: session))
        (buy.quantity, buy.price, buy.fees) = ("2.5", "66.0125", "1.25")
        #expect(try await buy.save() == nil)
        await eventually("the shares") { page.tiles.first?.value == "33" }
    }

    @Test func aSplitChangesTheHolding() async throws {
        let page = try await page("EXIN", in: ira)
        let split = try #require(
            PositionForm(.split, account: ira, position: page.editable, session: session))
        split.newShares = "2"
        #expect(try await split.save() == nil)
        await eventually("the split") { page.tiles.first?.value == "61" }
    }

    @Test func aNewPositionAppearsInTheAccount() async throws {
        let model = try #require(
            HoldingsModel(account: ira, choices: choices, session: session))
        model.start()
        await eventually("the holdings") { !model.rows.isEmpty }
        let form = try await form(.add)
        (form.symbol, form.quantity, form.costBasis) = ("EXBD", "10", "470.00")
        _ = try await form.save()
        await eventually("the position") { model.rows.contains { $0.name == "EXBD" } }
    }

    /// The server gives the lots in pages; the table is one list of all of them.
    @Test func everyPageOfTheLotsIsRead() async throws {
        let path = "/positions/{id}/lots"
        let whole = try #require(backend.handler(of: path))
        backend.answer(path) { request in
            let cursor = request.query.first { $0.name == "cursor" }?.value
            let asked = APIRequest(
                method: "GET", path: request.path,
                query: request.query.filter { $0.name != "cursor" }.map {
                    ($0.name, $0.value ?? "")
                })
            let answer = try whole(asked).decode(JSONValue.self)
            let lots = answer["lots"]?.elements ?? []
            let index = cursor.flatMap(Int.init) ?? 0
            return try .synthetic(
                answer.with([
                    "lots": .array([lots[index]]),
                    "next_cursor": index + 1 < lots.count ? .string("\(index + 1)") : .null,
                ]))
        }
        let page = try await page("EXTM", in: plan)
        #expect(page.lotRows.count == 5)
        #expect(Set(page.lotRows.compactMap(\.lot)).count == 3)
        page.showsClosedLots = true
        await eventually("the closed lots") { page.closedLotRows.count == 3 }
        #expect(page.lotRows.count == 5)
    }

    /// What stands beside each field is what the server would be sent.
    @Test func whatWasReadStandsBesideEachField() async throws {
        let form = try await form(.buy)
        #expect(form.reading("quantity") == nil && form.reading("price") == nil)
        form.quantity = "1,875"
        form.price = "2,500"
        form.fees = "1.5"
        #expect(form.reading("quantity") == "1875" && form.reading("price") == "2500.00")
        #expect(form.reading("fees") == "1.50")
        #expect(try body(form)["quantity"] == "1875")
        form.quantity = "1,87"
        #expect(form.reading("quantity") == nil && form.reading("day") == nil)
    }
}
