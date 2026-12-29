import Foundation
import Observation

/// A loan's own figures on its page: its terms, how it is paid off, and a what-if.
@MainActor @Observable public final class LoanModel {
    public let account: String
    /// Nil without terms, and until they are read: `areTermsRead` tells the two apart.
    public private(set) var terms: LoanTerms?
    public private(set) var areTermsRead = false
    public private(set) var termsProblem: ErrorWords?
    public private(set) var payoffProblem: ErrorWords?

    /// Asked a moment after the last change. The result of an earlier one never stands beside it.
    public var whatIf = WhatIf() { didSet { if whatIf != oldValue { ask(after: pause) } } }
    public private(set) var isUpdating = false
    public private(set) var whatIfProblem: String?

    /// Drawn anew with each answer, not with each look at it.
    public private(set) var chart: PayoffChart?

    private var baseline: LoanPayoff? { didSet { draw() } }
    private var scenario: LoanPayoff? { didSet { if scenario != oldValue { draw() } } }

    @ObservationIgnored private let client: PurserClient
    @ObservationIgnored private let reads: Reads
    @ObservationIgnored private let values: @MainActor () -> Values
    @ObservationIgnored private let pause: Duration
    @ObservationIgnored private var watches: [Watch] = []
    @ObservationIgnored private var asking: Task<Void, Never>?

    /// Nil without a server.
    public convenience init?(account: String, session: AppSession) {
        guard let client = session.client, let reads = session.reads else { return nil }
        self.init(account: account, client: client, reads: reads) { session.values }
    }

    init(
        account: String, client: PurserClient, reads: Reads, pause: Duration = .milliseconds(250),
        values: @escaping @MainActor () -> Values
    ) {
        self.account = account
        self.client = client
        self.reads = reads
        self.pause = pause
        self.values = values
    }

    isolated deinit { asking?.cancel() }

    /// With a what-if every figure is of its own read, so that all of them belong together.
    public var payoff: LoanPayoff? { scenario ?? baseline }

    private func draw() { chart = payoff.map { PayoffChart($0, values: values()) } }

    /// The balance chart gives way to the payoff, and waits until it is known which it is.
    public var replacesBalanceChart: Bool { terms != nil || !areTermsRead && termsProblem == nil }

    public func start() {
        guard watches.isEmpty else { return }
        watches = [
            reads.watch(.get(path("loan-terms")), as: LoanTerms?.self) { [weak self] in
                self?.take(terms: $0)
            },
            reads.watch(.get(path("payoff")), as: LoanPayoff?.self) { [weak self] in
                self?.take(payoff: $0)
            },
        ]
    }

    public func pauseReading() { for watch in watches { watch.pause() } }
    public func resumeReading() { for watch in watches { watch.resume() } }

    public func tryAgain() { reads.refresh(path("loan-terms"), path("payoff")) }

    private func path(_ part: String) -> String { "/accounts/\(account)/\(part)" }

    private func take(terms result: Result<LoanTerms?, PurserError>) {
        switch result {
        case .failure(let error): termsProblem = ErrorWords(error)
        case .success(let terms):
            termsProblem = nil
            areTermsRead = true
            self.terms = terms
            // A what-if goes with the terms it was tried on.
            if terms == nil { whatIf = WhatIf() }
        }
    }

    private func take(payoff result: Result<LoanPayoff?, PurserError>) {
        switch result {
        case .failure(let error): payoffProblem = ErrorWords(error)
        case .success(let payoff):
            payoffProblem = nil
            baseline = payoff
            // Another balance or schedule: the what-if is asked anew.
            ask(after: .zero)
        }
    }

    private func ask(after pause: Duration) {
        asking?.cancel()
        scenario = nil
        whatIfProblem = nil
        isUpdating = false
        guard let baseline,
            let query = whatIf.query(isAdjustable: baseline.isAdjustable, values())
        else { return }
        isUpdating = true
        let request = APIRequest.get(path("payoff"), query: query)
        asking = Task { [weak self, client] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else { return }
            do {
                let answer = try await client.get(request, as: LoanPayoff?.self)
                guard !Task.isCancelled else { return }
                self?.scenario = answer
            } catch {
                guard !Task.isCancelled else { return }
                self?.whatIfProblem = ErrorWords(error).sentence
            }
            self?.isUpdating = false
        }
    }
}
