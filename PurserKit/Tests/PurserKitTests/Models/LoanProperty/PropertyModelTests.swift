import Foundation
import Testing

@testable import PurserKit

/// The synthetic server plays back what the real one answered; these go through the models the
/// pages use.
@MainActor @Suite(.serialized) struct PropertyModelTests {
    private let backend = SyntheticBackend(rows: 60, scene: .loans)
    private let values = LoanSamples.values
    private let today = LoanSamples.today
    private let reads: Reads

    init() { reads = Reads(backend: backend, socket: nil) }

    private func writer(_ account: String) -> LoanPropertyWriter {
        LoanPropertyWriter(account: account, client: PurserClient(backend), reads: reads)
    }

    private func home() async -> PropertyModel {
        let model = PropertyModel(
            account: LoanSamples.home, client: PurserClient(backend), reads: reads
        ) { LoanSamples.values }
        model.start()
        await eventually("the property") {
            model.property != nil && model.isEquityRead && !model.free.isEmpty
                && model.name(of: LoanSamples.mortgage) != nil
        }
        return model
    }

    @Test func loansAreLinkedAndUnlinked() async throws {
        let model = await home()
        #expect(model.linked.map(\.name) == ["Mortgage"])
        #expect(Set(model.free.map(\.name)) == ["Family Loan", "Example Credit Line"])
        #expect(model.showsEquity && model.name(of: LoanSamples.mortgage) == "Mortgage")

        await model.setSecured(false, loan: LoanSamples.mortgage)
        #expect(model.linkProblem == nil)
        await eventually("no equity") { !model.showsEquity && model.linked.isEmpty }

        // Nobody recorded linking it anew, and what fails is said.
        await model.setSecured(true, loan: "unknown")
        #expect(model.linkProblem != nil && !model.isLinking)
    }

    @Test func anotherLoanIsLinked() async throws {
        let model = await home()
        let family = LoanSamples.number(of: "Family Loan")
        await model.setSecured(true, loan: family)
        await eventually("two loans") { model.equity?.loans.count == 2 }
        await eventually("both in the list") { model.linked.count == 2 }
    }

    @Test func aRecordedValueReachesThePage() async throws {
        let model = await home()
        var record = ValueRecord(today: today)
        record.amount = Money("470000.00")
        let answer = try await writer(LoanSamples.home).record(record)
        #expect(
            answer.result(isLoan: false, currency: "USD", values)
                == "Value set: a change of +$7,500.00 on Dec 26, 2026.")
        await eventually("the new value") { model.equity?.value == Money("470000") }
        await eventually("the account") { model.property?.balance == Money("470000") }
    }

    @Test func detailsReachThePage() async throws {
        let model = await home()
        var details = PropertyDetails(try #require(model.property?.asset))
        details.description = "Corner plot"
        details.reminder = "180"
        try await writer(LoanSamples.home).save(details)
        await eventually("the details") { model.property?.asset?.description == "Corner plot" }
        #expect(model.property?.asset?.reminder == 180)
    }

    @Test func aDisposalIsShownBeforeItIsDone() async throws {
        let model = await home()
        let disposal = DisposalModel(today: today, writer: writer(LoanSamples.home))
        #expect(try await disposal.confirm() == nil)
        try await disposal.ask()
        #expect(disposal.preview != nil)
        // The note changes no figure; the day does.
        disposal.disposal.note = "Sold"
        #expect(disposal.preview != nil)
        disposal.disposal.day = today.adding(days: -1)
        #expect(disposal.preview == nil)
        disposal.disposal = Disposal(today: today)
        try await disposal.ask()
        let done = try await disposal.confirm()
        #expect(
            done?.result(currency: "USD", values)
                == "Closed on Dec 26, 2026. Total loss: -$425,000.00.")
        await eventually("closed") { model.property?.isClosed == true }
    }

    // MARK: Terms

    @Test func termsAreAddedRefusedAndDeleted() async throws {
        let writer = writer(LoanSamples.mortgage)
        let terms = try #require(try await writer.terms())
        var draft = LoanTermsDraft(terms, today: today, values: values)
        draft.amount = Money("0")
        await #expect {
            try await writer.save(draft, values: values)
        } throws: {
            ErrorWords($0).sentence == "Original amount must be positive."
        }
        draft.amount = terms.amount
        draft.payment = Money("1500")
        try await writer.save(draft, values: values)
        #expect(try await writer.terms()?.payment == Money("1500"))
        try await writer.deleteTerms()
        #expect(try await writer.terms() == nil)
    }

    @Test func ratesAreChanged() async throws {
        let writer = writer(LoanSamples.number(of: "Example Credit Line"))
        let first = try #require(try await writer.terms())
        var rate = LoanRateDraft(today: today)
        rate.from = LoanSamples.day("2026-02-01")
        rate.rate = "8.75"
        rate.note = "Second change"
        try await writer.save(rate, values: values)
        #expect(try await writer.terms()?.rates.count == first.rates.count + 1)
    }

    @Test func theInterestCategoryIsAnExpense() async throws {
        let writer = writer(LoanSamples.mortgage)
        let categories = try await writer.interestCategories()
        let known = try #require(try await writer.terms()?.interestCategory)
        let path = try #require(categories.path(of: known))
        #expect(categories.number(of: path) == known)
        #expect(categories.list.choices.contains { $0.value == path })
        #expect(categories.list.choices.allSatisfy { $0.value.hasPrefix("expenses") })
        #expect(categories.path(of: "gone") == nil && categories.number(of: nil) == nil)
    }

    /// A household without the scene has its house and its mortgage, and nothing more.
    @Test func everyHouseholdHasItsMortgage() async throws {
        let client = PurserClient(SyntheticBackend(rows: 60))
        let accounts = try await client.get(.get("/accounts"), as: [SecuredLoan].self)
        #expect(accounts.filter { $0.type == "loan" }.map(\.name) == ["Mortgage"])
        let rows = try await client.get(
            .get("/transactions", query: [("account", LoanSamples.mortgage), ("limit", "5")]),
            as: JSONValue.self)
        #expect(rows["items"]?.elements.count == 5)
    }
}
