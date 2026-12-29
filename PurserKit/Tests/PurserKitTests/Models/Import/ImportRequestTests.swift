import Foundation
import Testing

@testable import PurserKit

@Suite struct ImportRequestTests {
    private func preview(_ request: JSONValue?, accounts: [JSONValue] = []) throws -> ImportPreview
    {
        try ImportSamples.preview(accounts: accounts, suggested: request)
    }

    @Test func itStartsFromTheSuggestionAndKeepsWhatItDoesNotKnow() throws {
        let request = ImportRequest(
            suggestedBy: try preview([
                "account_map": ["A": "assets.a"], "category_map": ["X": nil], "review": ["Look"],
                "balance_only_categories": nil,
            ]))
        #expect(
            JSONValue.object(request.members) == [
                "account_map": ["A": "assets.a"], "category_map": ["X": nil],
                "account_options": [:], "balance_only_categories": [], "review": ["Look"],
            ])
        #expect(request.target(of: "A") == .account("assets.a"))
        #expect(request.target(of: "B") == nil)
        #expect(request.place(of: "X") == .noCategory)
    }

    @Test func aTargetIsAnAccountANewOneOrNone() {
        var request = ImportRequest()
        request.send("A", to: .leaveOut)
        #expect(request.members["account_map"] == ["A": nil])
        #expect(request.target(of: "A") == .leaveOut)
        request.send("A", to: .create(name: "New", type: "checking", path: nil))
        #expect(
            request.members["account_map"]
                == ["A": ["create": ["name": "New", "type": "checking"]]])
        #expect(
            request.target(of: "A") == .create(name: "New", type: "checking", path: nil))
        request.send("A", to: nil)
        #expect(request.members["account_map"] == [:])
    }

    @Test func aCategoryIsInOnePlace() {
        var request = ImportRequest()
        request.send(category: "Auto:Fuel", to: .category("expenses.fuel"))
        #expect(request.members["category_map"] == ["Auto:Fuel": "expenses.fuel"])
        request.send(category: "Auto:Fuel", to: .noCategory)
        #expect(request.members["category_map"] == ["Auto:Fuel": nil])
        #expect(request.place(of: "Auto:Fuel") == .noCategory)
        request.send(category: "Auto:Fuel", to: .balanceAdjustment)
        #expect(request.members["category_map"] == [:])
        #expect(request.members["balance_only_categories"] == ["Auto:Fuel"])
        request.send(category: "Auto:Fuel", to: .own)
        #expect(request.members["balance_only_categories"] == [])
        #expect(request.place(of: "Auto:Fuel") == .own)
    }

    @Test func aSymbolKeepsWhoEntersItsPrices() {
        var request = ImportRequest([
            "investments": ["security_map": [:], "skip_providers": ["OTHER"]]
        ])
        request.setEntersPrices(true, of: "PLAN FUND")
        #expect(!request.entersPrices(of: "PLAN FUND"))
        request.setSymbol("expl", of: "PLAN FUND")
        request.setEntersPrices(true, of: "PLAN FUND")
        request.setSymbol("explan", of: "PLAN FUND")
        #expect(
            request.members["investments"]
                == [
                    "security_map": ["PLAN FUND": "explan"], "skip_providers": ["OTHER", "EXPLAN"],
                ])
        request.setSymbol(" ", of: "PLAN FUND")
        #expect(
            request.members["investments"] == ["security_map": [:], "skip_providers": ["OTHER"]])
    }

    @Test func anInvestmentHalfThatNamesNoAccountIsNotSent() throws {
        let preview = try preview(
            nil, accounts: [ImportSamples.account("Plan", ["investment": true])])
        var request = ImportRequest(["investments": ["security_map": [:]]])
        request.send("Plan", to: .leaveOut)
        #expect(request.toSend(for: preview).members["investments"] == .null)
        request.send("Plan", to: .account("assets.plan"))
        #expect(request.toSend(for: preview) == request)
    }

    @Test func anotherDateOrderKeepsTheChoicesThatStillFit() throws {
        let preview = try preview(
            ["account_map": ["A": "assets.a", "B": "assets.b"], "uncleared_older_than": nil],
            accounts: [ImportSamples.account("A"), ImportSamples.account("B")])
        var kept = ImportRequest()
        kept.send("A", to: .leaveOut)
        kept.send("Gone", to: .leaveOut)
        kept.setFlipsSigns(true, of: "A")
        kept.uncleared = ImportUnclearedRule(before: LedgerDay("2026-01-05"))
        let request = ImportRequest(suggestedBy: preview).keeping(kept, for: preview)
        #expect(request.members["account_map"] == ["A": nil, "B": "assets.b"])
        #expect(request.flipsSigns(of: "A"))
        #expect(request.uncleared?.before?.iso == "2026-01-05")
    }
}

/// A preview's parts, as small as they can be.
enum ImportSamples {
    static let counts: JSONValue = counts([:])

    static func counts(_ some: [String: Int]) -> JSONValue {
        let names = [
            "in_file", "would_import", "skipped_dedup", "skipped_cutoff", "skipped_unmapped",
            "skipped_zero_amount", "skipped_scheduled", "skipped_investment",
            "skipped_old_uncleared", "transfers", "one_leg_transfers", "promoted", "uncleared",
            "old_uncleared_posted",
        ]
        return .object(
            Dictionary(uniqueKeysWithValues: names.map { ($0, .number(Decimal(some[$0] ?? 0))) }))
    }

    static func account(_ name: String, _ other: [String: JSONValue] = [:]) -> JSONValue {
        let base: [String: JSONValue] = [
            "name": .string(name), "type": "checking", "transactions": 1, "counts": counts,
            "sign": ["suspect": false], "transfers_only": false,
        ]
        return .object(base.merging(other) { $1 })
    }

    static func preview(
        accounts: [JSONValue] = [], suggested: JSONValue? = nil, new: Int = 0,
        _ other: [String: JSONValue] = [:]
    ) throws -> ImportPreview {
        let base: [String: JSONValue] = [
            "accounts": .array(accounts), "category_details": [], "categories_created": [],
            "date_range": ["start": nil, "end": nil], "new_transactions": .number(Decimal(new)),
            "suggested_request": suggested ?? .null,
        ]
        return try decode(.object(base.merging(other) { $1 }))
    }

    static func account(_ json: JSONValue) throws -> ImportAccount { try decode(json) }

    static func decode<T: Decodable>(_ json: JSONValue, as type: T.Type = T.self) throws -> T {
        try Coding.decoder.decode(T.self, from: Coding.encoder.encode(json))
    }
}
