import Foundation
import Observation

/// A property's own figures on its page: what it is, its equity, and the loans it secures.
@MainActor @Observable public final class PropertyModel {
    public let account: String
    public private(set) var property: PropertyAccount?
    public private(set) var equity: Equity? {
        didSet { chart = equity.map { EquityChart($0, values: values()) } }
    }
    public private(set) var chart: EquityChart?
    public private(set) var isEquityRead = false
    public private(set) var equityProblem: ErrorWords?
    /// What the last link or unlink came to when it failed.
    public private(set) var linkProblem: String?
    public private(set) var isLinking = false

    private var accounts: [SecuredLoan] = []
    /// Hidden and closed ones too: a loan keeps its name.
    private var names: [String: String] = [:]

    @ObservationIgnored private let reads: Reads
    @ObservationIgnored private let values: @MainActor () -> Values
    @ObservationIgnored private let writer: LoanPropertyWriter
    @ObservationIgnored private var watches: [Watch] = []

    /// Nil without a server.
    public convenience init?(account: String, session: AppSession) {
        guard let client = session.client, let reads = session.reads else { return nil }
        self.init(account: account, client: client, reads: reads) { session.values }
    }

    init(
        account: String, client: PurserClient, reads: Reads,
        values: @escaping @MainActor () -> Values
    ) {
        self.values = values
        self.account = account
        self.reads = reads
        writer = LoanPropertyWriter(account: account, client: client, reads: reads)
    }

    private var path: String { "/accounts/\(account)" }

    public func start() {
        guard watches.isEmpty else { return }
        watches = [
            reads.watch(.get(path), as: PropertyAccount.self) { [weak self] in
                // The page itself says why the account could not be read.
                if let property = try? $0.get() { self?.property = property }
            },
            reads.watch(.get("\(path)/equity"), as: Equity.self) { [weak self] in self?.take($0) },
            reads.watch(
                .get("/accounts", query: [("include_balances", "true")]), as: [SecuredLoan].self
            ) { [weak self] in
                if let accounts = try? $0.get() { self?.accounts = accounts }
            },
            reads.watch(
                .get(
                    "/accounts", query: [("include_hidden", "true"), ("include_closed", "true")]),
                as: [SecuredLoan].self
            ) { [weak self] in
                guard let accounts = try? $0.get() else { return }
                self?.names = Dictionary(accounts.map { ($0.id, $0.name) }) { $1 }
            },
        ]
    }

    public func pauseReading() { for watch in watches { watch.pause() } }
    public func resumeReading() { for watch in watches { watch.resume() } }

    public func tryAgain() { reads.refresh("\(path)/equity") }

    private func take(_ result: Result<Equity, PurserError>) {
        switch result {
        case .failure(let error): equityProblem = ErrorWords(error)
        case .success(let equity):
            equityProblem = nil
            isEquityRead = true
            self.equity = equity
        }
    }

    /// Only with a loan is there a part that is owed.
    public var showsEquity: Bool {
        if let equity { return equity.hasLoans }
        return property?.loans.isEmpty == false || equityProblem != nil
    }

    public func name(of account: String) -> String? { names[account] }

    /// The loans it secures, and those it could.
    public var linked: [SecuredLoan] {
        accounts.filter { $0.type == "loan" && $0.securedBy == account }
    }
    public var free: [SecuredLoan] {
        accounts.filter { $0.type == "loan" && $0.securedBy == nil }
    }

    /// Links a loan to this property, or unlinks it.
    public func setSecured(_ isSecured: Bool, loan: String) async {
        guard !isLinking else { return }
        isLinking = true
        linkProblem = nil
        do {
            try await writer.setSecured(isSecured, loan: loan)
        } catch {
            linkProblem = ErrorWords(error).sentence
        }
        isLinking = false
    }
}
