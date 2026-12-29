import Foundation
import Testing

@testable import PurserKit

/// Import Lots, from a file to what the server made of it.
@MainActor @Suite(.serialized) final class LotImportModelTests {
    private let clock = TestClock()

    private func open(
        _ scene: SyntheticScene = .investmentsTax, symbol: String? = nil
    ) async throws -> LotImportModel {
        let session = await HoldingsModelTests.household(scene)
        return try #require(
            LotImportModel(
                account: TaxModelTests.taxable, symbol: symbol, session: session, clock: clock))
    }

    private func read(_ name: String, into model: LotImportModel) async throws {
        model.read(try #require(SyntheticInvestmentsTax.files[name]), named: "\(name).csv")
        #expect(model.isReading && model.status == "Reading…")
        await eventually("the answer") { !model.isReading }
    }

    // MARK: Requests

    @Test func aRequestNamesOnlyWhatWasChosen() throws {
        #expect(
            LotImportRequest(content: "a,b").body == ["content": "a,b", "basis_policy": "keep"])
        let all = LotImportRequest(
            content: "a,b", dates: .dayFirst, asOf: LedgerDay("2026-12-01"), isPartial: true,
            columns: ["quantity": "Qty"], symbol: "EXCO")
        #expect(
            all.body == [
                "content": "a,b", "basis_policy": "keep", "date_format": "dmy",
                "as_of": "2026-12-01", "completeness": "partial",
                "column_map": ["quantity": "Qty"], "symbol": "EXCO",
            ])
        let commit = try all.commit(into: "a", hash: "h", skippingRefused: true)
        guard case .data(let data, _) = commit.body else {
            Issue.record("no body")
            return
        }
        let sent = try Coding.decoder.decode(JSONValue.self, from: data)
        #expect(commit.path == "/accounts/a/lot-imports" && sent["expect_hash"] == "h")
        #expect(sent["dry_run"] == false && sent["skip_conflicts"] == true)
    }

    @Test func aRefusalSaysWhere() {
        #expect(
            LotField.list(["symbol", "acquired_on", "quantity"]) == "Symbol, Acquired and Shares")
        #expect(LotField.list(["symbol"]) == "Symbol")
        #expect(
            LotImportProblem.place("row 4, column 'Qty': not a number")
                == "Row 4, Qty: not a number")
        #expect(LotImportProblem.place("row 4: too short") == "Row 4: too short")
        #expect(LotImportProblem.place("the file is empty") == nil)
    }

    // MARK: Reading a file

    @Test func thePreviewIsTheServers() async throws {
        let model = try await open()
        #expect(model.importTitle == nil && !model.canImport)
        try await read("lots", into: model)
        #expect(model.status == "Lots as of Dec 26, 2026")
        #expect(model.rows.map(\.id) == ["EXBD", "EXIN", "EXOL", "EXTM"])
        func numbers(_ row: Int) -> [String?] {
            LotPlanColumn.allCases.dropFirst().map { model.rows[row].cells[$0]?.text }
        }
        #expect(numbers(0) == ["2", "0", "0", "0", "0"])
        #expect(numbers(1)[4] == "2" && numbers(2)[4] == "1")
        #expect(numbers(3) == ["0", "1", "0", "3", "0"])
        #expect(model.rows[1].children?.count == 2 && model.rows[0].children == nil)
        #expect(model.rows[1].children?[0].cells[.holding]?.text.isEmpty == false)
        #expect(model.importTitle == "Import the Rest" && model.canImport)
    }

    @Test func columnsNobodyKnowsAreChosenAndRemembered() async throws {
        let model = try await open()
        try await read("columns", into: model)
        #expect(model.showsColumns && !model.needsOnlySymbol && !model.canPreview)
        #expect(model.columnsWords == "Choose the columns for Symbol, Acquired and Shares.")
        #expect(model.fileColumns == ["Name", "Opened", "Held", "Paid"])
        model.choose("Opened", for: .acquired)
        model.choose("Held", for: .shares)
        model.choose("Paid", for: .cost)
        #expect(!model.canPreview && model.asksForSymbol)
        model.choose("Name", for: .symbol)
        #expect(model.canPreview && !model.asksForSymbol)
        model.previewWithChoices()
        await eventually("the preview") { model.importTitle == "Import" }
        #expect(!model.showsColumns && model.canChangeColumns)
        model.changeColumns()
        #expect(model.showsColumns && model.importTitle == nil && model.chosen[.symbol] == "Name")
        // The next file of the account starts with them.
        try await read("columns", into: model)
        #expect(model.chosen[.acquired] == "Opened" && model.canPreview)
    }

    @Test func aFileOfOneHoldingIsGivenItsSymbol() async throws {
        let model = try await open(symbol: "EXBD")
        try await read("one-holding", into: model)
        #expect(model.needsOnlySymbol && !model.showsColumns && model.symbol == "EXBD")
        model.symbol = " exbd "
        model.previewWithChoices()
        await eventually("the preview") { model.importTitle == "Import" }
        #expect(model.rows.map(\.id) == ["EXBD"])
    }

    @Test func theOrderOfDatesIsAskedFor() async throws {
        let model = try await open()
        try await read("dates", into: model)
        #expect(model.problemWords == "Pick the date order: MM/DD or DD/MM.")
        #expect(model.importTitle == nil)
        model.dates = .dayFirst
        await eventually("the preview") { model.canImport }
        #expect(model.problemWords == nil)
    }

    @Test func aRowThatCannotBeReadIsNamed() async throws {
        let model = try await open()
        try await read("unreadable", into: model)
        #expect(model.problemWords == "Row 2, Quantity: invalid amount: 'many'")
    }

    @Test func aFileTooLargeIsNotRead() async throws {
        let model = try await open()
        let file = FileManager.default.temporaryDirectory
            .appending(path: "lots-\(UUID().uuidString).csv")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(repeating: 0x61, count: 5_000_001).write(to: file)
        model.choose(file)
        #expect(model.problemWords == LotImportModel.tooLarge && !model.isReading)
        #expect(model.fileName == file.lastPathComponent)
    }

    @Test func someLotsOnlyIsAskedAnew() async throws {
        let model = try await open()
        try await read("lots", into: model)
        model.isPartial = true
        #expect(!model.canImport && model.rows.isEmpty)
        await eventually("the preview") { model.canImport }
        #expect(model.rows.reduce(0) { $0 + ($1.children?.count ?? 0) } == 1)
        #expect(model.rows.contains { $0.cells[.updated]?.text != "0" })
    }

    // MARK: Importing

    @Test func theRestGoesInOnceAndTheFileIsKnownAfterwards() async throws {
        let model = try await open()
        try await read("lots", into: model)
        model.importNow()
        // A second press before the answer does nothing.
        #expect(model.isImporting && !model.canImport)
        model.importNow()
        await eventually("the import") { model.outcome != nil }
        #expect(
            model.outcome
                == "Imported: 2 new lots and 1 closed lot, as of Dec 26, 2026. Skipped EXIN, EXOL.")
        #expect(model.isLocked && model.importTitle == nil)
    }

    @Test func aFileThatWentInIsNotImportedAgain() async throws {
        let session = await HoldingsModelTests.household(.investmentsTax)
        func model() throws -> LotImportModel {
            try #require(LotImportModel(account: TaxModelTests.taxable, session: session))
        }
        let first = try model()
        try await read("sale", into: first)
        #expect(first.importTitle == "Import")
        first.importNow()
        await eventually("the import") { first.outcome != nil }
        let again = try model()
        try await read("sale", into: again)
        #expect(again.status == "Imported before, as of Dec 26, 2026. Nothing to change.")
        #expect(again.importTitle == nil && !again.canImport && again.rows.isEmpty)
    }

    /// The answer is lost and the server is asked what it has: the import is sent once.
    @Test(arguments: ["lots", "sale"])
    func anImportWhoseAnswerIsLostIsNotSentAgain(_ file: String) async throws {
        let model = try await open(.lostLots)
        try await read(file, into: model)
        model.importNow()
        await eventually("what became of it") { model.outcome != nil }
        #expect(
            model.outcome == "The lots were imported, as of Dec 26, 2026."
                + (file == "lots" ? " Skipped EXIN, EXOL." : ""))
        #expect(!model.canImport && !model.canCheckAgain)
    }
}
