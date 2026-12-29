import Foundation
import Testing

@testable import PurserKit

/// The merge sheet on the synthetic household, whose Joint Checking has entries that wait.
@MainActor @Suite(.serialized) struct MergeModelTests {
    private let household = SyntheticBackend(rows: 60)
    private let account = "3b757044-261b-4b31-80ae-4b4b14405c46"
    private var writer: AccountWriter { OptionSamples.writer(household, account) }

    private func model(row: String? = nil, entries: [(transaction: String, line: Int)] = [])
        async throws -> MergeModel
    {
        let model = MergeModel(
            try await writer.settings(), writer: writer, values: OptionSamples.values, row: row,
            entries: entries)
        await model.read()
        return model
    }

    private func entry(_ model: MergeModel, _ amount: String) throws -> String {
        try #require(model.entries.first { $0.amount == Money(amount) }).id
    }

    private func row(_ model: MergeModel, _ amount: String) throws -> String {
        try #require(model.rows.first { $0.amount == Money(amount) }).id
    }

    @Test func twoEntriesBecomeOneBankRow() async throws {
        let model = try await model()
        #expect(model.entries.count == 3 && !model.canMerge && model.previewWords == nil)
        #expect(model.totals == "Split entries $0.00 · Bank transactions $0.00")
        model.tick(rows: [try row(model, "300.00")], true)
        model.tick(entries: [try entry(model, "100.00")], true)
        #expect(
            model.totals
                == "Split entries $100.00 · Bank transactions $300.00 · Difference $200.00")
        #expect(!model.canMerge && model.link == nil)
        model.tick(entries: [try entry(model, "200.00")], true)
        #expect(model.totals.hasSuffix("Difference $0.00 · The two sides agree."))
        await eventually("the preview") { model.canMerge }
        #expect(
            model.previewWords?.hasPrefix(
                "Matching makes the bank transaction the record on this account, ")
                == true)
        #expect(
            model.previewWords?.contains("$300.00, covering 2 split entries. The entries leave")
                == true)
        // The preview is of these ticks only.
        model.tick(entries: [try entry(model, "200.00")], false)
        #expect(model.previewWords == nil && !model.canMerge)
        model.tick(entries: [try entry(model, "200.00")], true)
        await eventually("the preview") { model.canMerge }
        try await model.merge(model.confirm())
        let after = try await self.model()
        #expect(after.entries.map(\.amount) == [Money("325.0000")])
    }

    @Test func onePairOnlyCanOfferARule() async throws {
        let model = try await model()
        model.tick(rows: [try row(model, "325.00")], true)
        model.tick(entries: [try entry(model, "325.00")], true)
        #expect(model.link != nil)
        await eventually("the preview") { model.previewWords != nil }
        let selection = model.selection
        var options = LinkOptions()
        options.makesRule = true
        let body = selection.body(account: account, options: options, dryRun: false)
        #expect(body["create_rule"] == true && body["link_earlier"] == nil)
        #expect(
            selection.body(account: account, options: options, dryRun: true)["create_rule"] == nil)
        model.tick(entries: [try entry(model, "100.00")], true)
        #expect(model.link == nil)
    }

    /// A refusal, or an answer that was lost, does not stay over the next one.
    @Test func theSameTicksAreAskedAgain() async throws {
        let model = try await model()
        let working = try #require(household.handler(of: "/merges"))
        household.answer("/merges") { _ in
            throw SyntheticRefusal(status: 422, sentence: "not now")
        }
        model.tick(rows: [try row(model, "325.00")], true)
        model.tick(entries: [try entry(model, "325.00")], true)
        await eventually("the refusal") { model.refusalWords != nil }
        #expect(!model.canMerge)
        household.answer("/merges", with: working)
        model.tick(rows: [try row(model, "325.00")], false)
        #expect(model.refusalWords == nil)
        model.tick(rows: [try row(model, "325.00")], true)
        await eventually("the preview") { model.canMerge }
        #expect(model.refusalWords == nil)
    }

    @Test func aCombinationComesTicked() async throws {
        let first = try await model()
        let ids = try [entry(first, "100.00"), entry(first, "200.00")].map { id in
            try #require(first.entries.first { $0.id == id })
        }
        let model = try await model(
            row: try row(first, "300.00"), entries: ids.map { ($0.transaction, $0.line) })
        #expect(model.selection.agrees)
        await eventually("the preview") { model.canMerge }
    }

    @Test func totalsKeepFourPlacesAndTheSign() {
        func entry(_ amount: String) -> MergeModel.Entry {
            .init(
                transaction: amount, line: 0, date: nil, name: "", amount: Money(amount)!, note: "")
        }
        let selection = MergeModel.Selection(
            entries: [entry("-0.1000"), entry("-0.2001")],
            rows: [.init(id: "r", date: nil, name: "", amount: Money("-0.3")!, status: "")])
        #expect(selection.entriesTotal == Money("-0.3001"))
        #expect(selection.difference == Money("0.0001") && !selection.agrees)
    }

    @Test func anAccountWithoutEntriesSaysSo() async throws {
        let writer = OptionSamples.writer(StubBackend("[]"))
        let model = MergeModel(
            try OptionSamples.account("checking"), writer: writer, values: OptionSamples.values)
        await model.read()
        #expect(model.isEmpty)
    }

    @Test func aFailureIsSaid() async throws {
        let writer = OptionSamples.writer(StubBackend(status: 422, #"{"detail":"not now"}"#))
        let model = MergeModel(
            try OptionSamples.account("checking"), writer: writer, values: OptionSamples.values)
        await model.read()
        #expect(model.problem?.hasPrefix("Could not load the split entries: ") == true)
        #expect(!model.isEmpty)
    }
}
