import Foundation
import Testing

@testable import PurserKit

@Suite struct ImportWordsTests {
    private let values = Values(locale: Locale(identifier: "en_US"), timeZone: .gmt)

    private func problem(
        _ status: Int, _ detail: JSONValue, _ kind: ImportKind = .quicken
    ) throws -> ImportProblem {
        let body = try Coding.encoder.encode(["detail": detail] as JSONValue)
        let error = try #require(PurserError(APIAnswer(status: status, body: body)))
        return ImportProblem(error, kind: kind)
    }

    // MARK: Problems

    @Test func eachRefusalOfAFileSaysWhatToDo() throws {
        let inUse = try problem(409, ["code": "in_use", "message": "locked"])
        #expect(inUse.title == "Quicken still has this file open")
        #expect(inUse.detail == "locked")
        let damaged = try problem(422, ["code": "damaged", "message": "x"])
        #expect(damaged.title == "The file is damaged")
        #expect(damaged.advice.contains("File › Validate"))
        for code: JSONValue in ["not_a_database", "not_quicken"] {
            let other = try problem(422, ["code": code, "message": "x"])
            #expect(other.title == "This is not a Quicken for Mac data file")
        }
        #expect(
            try problem(422, ["code": "unsupported_schema", "message": "x"]).title
                == "This Quicken version's file is not one Purser can read yet")
        #expect(
            try problem(422, ["code": "too_large", "message": "x"]).advice
                .contains("purser import-quicken"))
        #expect(try problem(503, "busy").title == "Purser could not start reading the file")
        #expect(try problem(422, "QIF line 41: bad date", .qif).detail == "QIF line 41: bad date")
    }

    @Test func aFileThatIsTooLargeNamesTheLimit() throws {
        let sentence: JSONValue = "request body too large: the limit is 33554432 bytes"
        let quicken = try problem(413, sentence)
        #expect(quicken.advice.hasPrefix("The limit is 32 MB. "))
        #expect(quicken.advice.contains("purser import-quicken"))
        let csv = try problem(413, sentence, .csv)
        #expect(csv.advice.contains("PURSER_MAX_REQUEST_BYTES"))
        #expect(!csv.advice.contains("import-quicken"))
    }

    // MARK: Accounts

    private func need(
        _ name: String, _ other: [String: JSONValue], _ map: JSONValue = [:]
    ) throws -> String? {
        try ImportSamples.account(ImportSamples.account(name, other))
            .need(ImportRequest(["account_map": map]), values)
    }

    private func alike(closed: Bool) -> JSONValue {
        [
            "id": "x", "path": "liabilities.card", "match": "name", "closed": .bool(closed),
            "review": "look at it",
        ]
    }

    @Test func anAccountSaysWhyItNeedsThePerson() throws {
        let made: JSONValue = ["A": ["create": [:]]]
        #expect(try need("A", [:], made) == nil)
        #expect(
            try #require(try need("A", ["closed": true, "existing_account": alike(closed: false)]))
                == "A Purser account named alike, liabilities.card, is open; this one is closed. "
                + "Same account?")
        #expect(
            try #require(try need("A", ["existing_account": alike(closed: true)]))
                .contains("is closed and takes no new rows"))
        #expect(
            try #require(try need("A", ["quicken_type": "Asset", "suggested_type": nil]))
                .contains("“Asset”"))
        #expect(
            try need("__default__", [:])
                == "The file names no account. Choose where its rows go.")
        #expect(
            try #require(try need("A", [:], ["A": nil]))
                .contains("another account of the file takes its suggested path"))
        #expect(try #require(try need("A", [:])).contains("No account path can be made"))
        #expect(try need("A", ["transfers_only": true]) == nil)
    }

    @Test func aHistoryIsItsYearsAndItsLastMonth() throws {
        let open: [String: JSONValue] = ["first_date": "2014-03-02", "last_date": "2026-12-20"]
        #expect(
            try ImportSamples.account(ImportSamples.account("A", open)).span(values)
                == "2014 to Dec 2026")
        let closed = open.merging(["closed": true]) { $1 }
        #expect(
            try ImportSamples.account(ImportSamples.account("A", closed)).span(values)
                == "2014 to 2026")
    }

    // MARK: Categories

    private func category(_ other: [String: JSONValue] = [:]) throws -> ImportCategory {
        let base: [String: JSONValue] = [
            "name": "Auto:Fuel", "entries": 2, "total": "-18.0000",
            "resolves_to": [["path": "expenses.auto.fuel", "total": "-18.0000", "exists": false]],
        ]
        return try ImportSamples.decode(.object(base.merging(other) { $1 }))
    }

    @Test func aNameWithoutAPathStaysApartUntilItIsPlaced() throws {
        let bad = try category(["name": "???", "resolves_to": [], "error": "yields no path"])
        var request = ImportRequest()
        #expect(bad.group(request, known: []) == .unplaced)
        #expect(bad.isUnplaced(request))
        request.send(category: "???", to: .noCategory)
        #expect(bad.group(request, known: []) == .matched)
        #expect(!bad.isUnplaced(request))
        #expect(try category().group(request, known: []) == .created)
        request.send(category: "Auto:Fuel", to: .category("expenses.fuel"))
        #expect(try category().group(request, known: ["expenses.fuel"]) == .matched)
    }

    // MARK: Review

    private func review(
        _ preview: ImportPreview, _ request: ImportRequest = ImportRequest(), stale: Bool = false
    ) -> ImportReview {
        ImportReview(
            preview, request: request, kind: .quicken, startsWithRule: false, isStale: stale,
            leftOut: [], known: [], values: values)
    }

    @Test func theRowsToImportAreTheFilesLessTheSkipped() throws {
        let counts: ImportCounts = try ImportSamples.decode(
            ImportSamples.counts(["in_file": 214, "skipped_cutoff": 3]))
        #expect(counts.toImport == 211)
    }

    @Test func nothingIsNewOnlyWhenNothingWouldBePostedEither() throws {
        func file(_ counts: [String: Int], new: Int = 0) throws -> ImportPreview {
            try ImportSamples.preview(
                accounts: [ImportSamples.account("A", ["counts": ImportSamples.counts(counts)])],
                new: new)
        }
        let old = try file(["in_file": 3, "skipped_dedup": 3])
        #expect(old.isNothingNew)
        #expect(
            ImportReview.nothingNew(old, values)
                == "All 3 transactions are already in Purser. Importing it again would add nothing."
        )
        #expect(!(try file(["in_file": 3, "skipped_dedup": 2], new: 1).isNothingNew))
        let promoted = try file(["in_file": 3, "promoted": 1, "skipped_dedup": 2])
        #expect(!promoted.isNothingNew && promoted.hasAnythingToDo)
        #expect(review(promoted).button == "Post 1 Row")
        #expect(review(try file(["in_file": 1], new: 1)).button == "Import 1 Transaction")
        #expect(!(try file(["in_file": 2]).hasAnythingToDo))
    }

    @Test func anOverlapOffersTheServersCutoff() throws {
        let preview = try ImportSamples.preview(
            new: 118,
            [
                "overlaps": [
                    [
                        "file_accounts": ["Checking"], "rows": 118, "held_rows": 120,
                        "account": ["id": "1", "path": "Checking"], "cutoff": "2025-01-01",
                        "months": [["month": "2024-11"], ["month": "2024-12"]],
                    ]
                ]
            ])
        let notice = try #require(review(preview).notices.first)
        #expect(notice.title == "Read this first: Checking may get some months twice")
        #expect(
            notice.text.hasPrefix(
                "It already holds 120 rows in 2 months this file adds 118 to (Nov 2024, Dec 2024)."
            ))
        #expect(notice.button == "Import Only What Is Older Than Jan 1, 2025")
        #expect(notice.act == .cutOff(LedgerDay("2025-01-01")!, accounts: ["Checking"]))
    }

    // MARK: Result

    private func report(
        _ other: [String: JSONValue], accounts: [ImportPurserAccount] = [],
        currencies: [String: String] = ["B": "USD", "D": "USD"]
    ) throws -> ImportReport {
        let base: [String: JSONValue] = [
            "new_transactions": 3, "promoted": 0, "accounts_created": [], "categories_created": [],
            "per_account": [:], "uncategorized": 0, "transfers_unpaired": ["count": 0],
        ]
        var known = Currencies()
        for (name, currency) in currencies { known.add(currency, for: [name]) }
        return ImportReport(
            try ImportSamples.decode(.object(base.merging(other) { $1 })), leftOut: [],
            known: accounts, currencies: known, values: values)
    }

    private func checked(_ name: String, _ status: String, _ balances: JSONValue = []) -> JSONValue
    {
        ["file_account": .string(name), "status": .string(status), "balances": balances]
    }

    @Test func whatQuickenAndPurserAgreeOnIsCounted() throws {
        let all = try report([
            "reconciliation": [
                checked("A", "matches"), checked("B", "explained"), checked("C", "matches"),
            ]
        ])
        #expect(all.checked == "3 accounts match Quicken's balance at every year end.")
        #expect(all.checks.isEmpty)
        let years: JSONValue = [
            [
                "as_of": "2023-12-31", "file_balance": "1.00", "ledger_balance": "1.00",
                "difference": "0.00",
            ],
            [
                "as_of": "2024-12-31", "file_balance": "10.00", "ledger_balance": "7.50",
                "difference": "2.50",
            ],
        ]
        let some = try report([
            "reconciliation": [
                checked("A", "matches"), checked("B", "differs", years), checked("C", "differs"),
            ],
            "left_open": [["file_account": "D", "reason": "balance", "balance": "12.00"]],
        ])
        #expect(
            some.checked
                == "1 account matches Quicken's balance at every year end. 2 differ, and 1 stays "
                + "open.")
        let first = try #require(some.checks.first)
        #expect(
            [first.place, first.file, first.purser, first.difference]
                == ["Dec 31, 2024", "$10.00", "$7.50", "$2.50"])
        #expect(some.checks.last?.reason == "Left open: it holds $12.00")
    }

    /// The server's answer has no currency; the account it is about does.
    @Test func theResultIsInTheAccountsCurrency() throws {
        let year: JSONValue = [
            [
                "as_of": "2024-12-31", "file_balance": "10.00", "ledger_balance": "7.50",
                "difference": "2.50",
            ]
        ]
        let result: [String: JSONValue] = [
            "reconciliation": [
                [
                    "file_account": "B", "status": "differs", "balances": year,
                    "account": ["id": "b", "path": "assets.berlin"],
                ],
                checked("C", "differs", year),
            ],
            "left_open": [["file_account": "D", "reason": "balance", "balance": "12.00"]],
        ]
        let berlin = ImportPurserAccount(
            id: "b", path: "assets.berlin", name: "Berlin", type: "checking", isClosed: false,
            isVirtual: false, hasFeed: false, currency: "EUR")
        let checks = try report(
            result, accounts: [berlin], currencies: ["C": "GBP", "D": "EUR"]
        ).checks
        #expect(checks.map(\.difference) == ["€2.50", "£2.50", ""])
        #expect(checks.last?.reason == "Left open: it holds €12.00")
        #expect(try report(result, currencies: [:]).checks[0].file == "10.00")
    }

    @Test func aCategorysTotalIsInItsAccountsCurrency() throws {
        let category: ImportCategory = try ImportSamples.decode([
            "name": "Food", "entries": 2, "total": "-12.50", "resolves_to": [],
        ])
        func total(_ currency: String) -> String {
            ImportCategoryRow(
                category, request: ImportRequest(), known: [],
                names: PathNames([(path: "expenses.food", name: "Food")]),
                currency: currency, values: values
            ).total
        }
        #expect(total("EUR") == "-€12.50")
        #expect(total(Values.unknownCurrency) == "-12.50")
    }

    @Test func aFilesAccountHasTheCurrencyOfWhereItGoes() throws {
        let berlin = ImportPurserAccount(
            id: "b", path: "assets.berlin", name: "Berlin", type: "checking", isClosed: false,
            isVirtual: false, hasFeed: false, currency: "EUR")
        let plain = try ImportSamples.account(ImportSamples.account("Bank"))
        let pounds = try ImportSamples.account(
            ImportSamples.account("Old", ["currency": "GBP"]))
        #expect(plain.currency(.account("assets.berlin"), known: [berlin]) == "EUR")
        #expect(pounds.currency(.account("b"), known: [berlin]) == "EUR")
        #expect(pounds.currency(.create(name: nil, type: nil, path: nil), known: []) == "GBP")
        #expect(plain.currency(.create(name: nil, type: nil, path: nil), known: []) == "USD")
        #expect(plain.currency(.leaveOut, known: [berlin]) == nil)
    }

    @Test func aResultThatOnlyPostedSaysSo() throws {
        #expect(try report([:]).title == "Imported 3 new transactions")
        #expect(
            try report(["new_transactions": 0, "promoted": 1]).title
                == "Posted 1 transaction already in Purser")
        #expect(
            try report(["accounts_created": ["a", "b"], "categories_created": ["c"]]).summary
                == "2 accounts and 1 category were created.")
    }
}
