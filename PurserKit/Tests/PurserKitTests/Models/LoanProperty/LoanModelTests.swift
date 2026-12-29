import Foundation
import Synchronization
import Testing

@testable import PurserKit

@MainActor @Suite(.serialized) struct LoanModelTests {
    private let values = LoanSamples.values

    private func model(_ backend: any PurserBackend, _ account: String = "loan-1") -> LoanModel {
        LoanModel(
            account: account, client: PurserClient(backend),
            reads: Reads(backend: backend, socket: nil), pause: .milliseconds(20)
        ) { LoanSamples.values }
    }

    private nonisolated static let terms: JSONValue = [
        "account_id": "loan-1", "kind": "mortgage", "original_amount": "450000.0000",
        "started_on": "2023-03-24", "term_months": 360, "first_payment_on": "2023-05-01",
        "payment_frequency": "monthly", "interest_method": "monthly", "annual_rate": "6.3750",
        "required_payment": "2807.4100", "initial_required_payment": "2807.4100",
        "interest_category_id": "cat-interest", "interest_only_until": nil, "balloon_on": nil,
        "adjustable": nil,
        "rates": [
            [
                "effective_on": "2023-03-24", "annual_rate": "6.3750", "payment": "2807.4100",
                "note": nil,
            ]
        ],
    ]

    @Test func theFiguresOfAWhatIfBelongTogether() async throws {
        let asked = Mutex<[[String]]>([])
        let backend = StubBackend { request in
            guard request.path.hasSuffix("/payoff") else { return try .synthetic(Self.terms) }
            guard !request.query.isEmpty else { return try .synthetic(LoanSamples.payoff) }
            asked.withLock {
                $0.append(request.query.map { "\($0.name)=\($0.value ?? "")" })
            }
            return try .synthetic(
                LoanSamples.scenario().with(["interest_paid_to_date": "102480.76"]))
        }
        let model = model(backend)
        model.start()
        await eventually("the payoff") { model.payoff != nil && model.terms != nil }
        #expect(model.payoff?.interestPaid == Money("102470.76"))

        // An amount without its day asks nothing.
        model.whatIf.onceAmount = "10,000.00"
        #expect(!model.isUpdating && !model.whatIf.canRecast)
        model.whatIf.onceOn = LoanSamples.day("2027-03-01")
        model.whatIf.recasts = true
        #expect(model.isUpdating)
        await eventually("the what-if") { model.payoff?.whatIf != nil }
        #expect(!model.isUpdating)
        #expect(model.payoff?.interestPaid == Money("102480.76"))
        // Typed quickly, it is asked once.
        #expect(
            asked.withLock { $0 } == [
                ["once_amount=10000.00", "once_on=2027-03-01", "recast=true"]
            ])

        // The last result does not stand beside another question.
        model.whatIf.extra = "55"
        #expect(model.payoff?.whatIf == nil && model.isUpdating)
        await eventually("the next one") { model.payoff?.whatIf != nil }
        model.whatIf = WhatIf()
        #expect(model.payoff?.whatIf == nil && !model.isUpdating)
        #expect(model.payoff?.interestPaid == Money("102470.76"))
    }

    @Test func aRefusedWhatIfLeavesTheLoanAsItIs() async throws {
        let backend = SyntheticBackend(rows: 60)
        let model = model(backend, LoanSamples.mortgage)
        model.start()
        await eventually("the payoff") { model.payoff != nil }
        model.whatIf.extra = "-5"
        await eventually("the refusal") { model.whatIfProblem != nil }
        #expect(model.payoff?.whatIf == nil && !model.isUpdating)
        model.whatIf.extra = "200"
        #expect(model.whatIfProblem == nil)
        await eventually("the what-if") { model.payoff?.whatIf != nil }
        #expect(
            model.payoff?.scenarioSummary(values)?.hasPrefix("The what-if is ") == true)
        #expect(model.payoff?.curves.whatIf != nil)
    }

    @Test func aLoanWithoutTermsHasNoPayoff() async throws {
        let backend = SyntheticBackend(rows: 60, scene: .loans)
        let model = model(backend, LoanSamples.number(of: "Family Loan"))
        model.start()
        await eventually("the terms") { model.areTermsRead }
        #expect(model.terms == nil && model.payoff == nil && model.termsProblem == nil)
    }

    @Test func aFailedReadIsSaidAndTriedAgain() async throws {
        let isDown = Mutex(true)
        let backend = StubBackend { request in
            if isDown.withLock({ $0 }) {
                let detail: JSONValue = ["detail": "The payoff could not load."]
                return .synthetic(try Coding.encoder.encode(detail), status: 422)
            }
            return try .synthetic(
                request.path.hasSuffix("/payoff") ? LoanSamples.payoff : Self.terms)
        }
        let model = model(backend)
        model.start()
        await eventually("the problem") { model.payoffProblem != nil }
        #expect(model.payoffProblem?.sentence == "The payoff could not load.")
        #expect(!model.areTermsRead)
        isDown.withLock { $0 = false }
        model.tryAgain()
        await eventually("the payoff") { model.payoff != nil && model.areTermsRead }
        #expect(model.payoffProblem == nil)
    }

    @Test func theRateIsAskedOfAnAdjustableLoanOnly() {
        var whatIf = WhatIf()
        whatIf.rate = "9.5%"
        func words(_ isAdjustable: Bool) -> [String]? {
            whatIf.query(isAdjustable: isAdjustable, values)?.map { "\($0.0)=\($0.1)" }
        }
        #expect(words(false) == nil)
        #expect(words(true) == ["rate=9.5"])
        whatIf.extra = "abc"
        #expect(whatIf.problem(in: \.extra, values) == "Enter an amount such as 1234.50.")
        #expect(words(true) == ["rate=9.5"])
        // Half of a one-time payment is no question, and recasting is about the whole of it.
        whatIf.onceOn = LoanSamples.today
        whatIf.recasts = true
        #expect(!whatIf.canRecast && words(true) == ["rate=9.5"])
    }
}
