import CryptoKit
import Foundation
import Synchronization

/// Answers the app without a server: recorded answers for most reads, and a ledger in memory for
/// the register. Everything is synthetic, and the same in every run.
///
/// A page adds what it reads in `Synthetic/<Page>/`:
///
///     extension SyntheticBackend {
///         func answerSpending() { answer("/spending/…", fixture: "Spending/groups") }
///     }
///
/// A request nothing answers is refused with a sentence that names it, never with an empty answer.
public final class SyntheticBackend: PurserBackend {
    public typealias Handler = @Sendable (APIRequest) throws -> APIAnswer

    private struct Route: Sendable {
        let segments: [String]
        let handler: Handler

        var placeholders: Int { segments.count { $0.hasPrefix("{") } }

        /// A `{name}` segment stands for any one segment.
        func matches(_ path: [String]) -> Bool {
            segments.count == path.count
                && zip(segments, path).allSatisfy { $0 == $1 || $0.hasPrefix("{") }
        }
    }

    private let routes = Mutex<[Route]>([])
    let register: SyntheticRegister
    let agent: SyntheticAgent

    /// `rows` in the largest account. A `scene` is another household than the recorded one.
    public init(rows: Int = 50_000, scene: SyntheticScene? = nil) {
        register = SyntheticRegister(rows: rows)
        agent = SyntheticAgent(register: register)
        for (path, fixture) in [
            ("/auth/me", "person"), ("/clock", "clock"), ("/categories", "categories"),
            ("/connections", "connections"), ("/connections/inventory", "connections-inventory"),
            ("/charts/net-worth", "net-worth"),
            ("/charts/spending", "spending"), ("/budgets/{id}/charts/actual", "budget"),
        ] {
            answer(path, fixture: fixture)
        }
        answer("/accounts") { [register] in try register.accounts($0) }
        answer("/accounts/{id}/charts/balance") { [register] in try register.balanceChart($0) }
        answer("/transactions") { [register] in try register.page($0) }
        answer("/transactions/selection/totals") { [register] in try register.totals($0) }
        answer("/payees") { [register] in try register.payees($0) }
        // Before the pages whose own data it also shows.
        answerOverview()
        // After the Overview's, whose answers it adds the periods to.
        answerBudgets()
        answerBills()
        answerAccounts()
        answerAgent()
        // After the agent's: it answers one transaction too, and knows this account's own rows.
        let account = answerAccount()
        answerAttention()
        // After the agent's: its settings are some of the server's.
        answerSettings(scene == .member ? .member : .administrator)
        answerTransactions()
        // A change of a row it does not know goes to whatever answered it before.
        answerAccountEditing(account)
        // After the account's, which answers the same paths for the pages of accounts.
        answerOverviewLists()
        // After the settings', which hold what these change.
        answerSettingsAdministrators()
        answerSpending()
        answerImport(losesAnswers: scene == .lostImport)
        let hasTaxes = scene == .investmentsTax || scene == .lostLots
        answerInvestments(everyAccount: scene == .investments || hasTaxes)
        answerInvestmentsTax(everyAccount: hasTaxes, losesAnswers: scene == .lostLots)
        answerAnalysis(everyAccount: scene == .investments || hasTaxes)
        if scene == .loans { addLoans() }
        // What it changes on an account shows on every page.
        answerAccountOptions(account)
        // Last: a loan and a property have changes of their own.
        answerLoanProperty(everyLoan: scene == .loans)
        if let scene { answer(scene) }
    }

    /// Answers a path. In it `{id}` stands for any one segment, unless the path itself is answered
    /// too. A path answered again gets the newer answer, so a page can replace what is here.
    public func answer(_ path: String, with handler: @escaping Handler) {
        let route = Route(segments: Self.segments(path), handler: handler)
        routes.withLock { $0.insert(route, at: 0) }
    }

    /// What answers a path now, for a page that adds to it.
    func handler(of path: String) -> Handler? {
        let path = Self.segments(path)
        return routes.withLock { routes in
            // The first of the smallest, which is the newest.
            routes.filter { $0.matches(path) }.min { $0.placeholders < $1.placeholders }?.handler
        }
    }

    /// Answers reads of a path with a file of `Fixtures/`, named without its extension.
    public func answer(_ path: String, fixture: String) {
        answer(path) { request in
            guard request.method == "GET" else { throw SyntheticRefusal.unanswered(request) }
            return .synthetic(try Self.fixture(fixture))
        }
    }

    public func send(_ request: APIRequest) async throws -> APIAnswer {
        try Task.checkCancellation()
        do {
            guard let handler = handler(of: request.path) else {
                throw SyntheticRefusal.unanswered(request)
            }
            return try handler(request)
        } catch let refusal as SyntheticRefusal {
            let detail: JSONValue = ["detail": .string(refusal.sentence)]
            return .synthetic(try Coding.encoder.encode(detail), status: refusal.status)
        }
    }

    static func fixture(_ name: String) throws -> Data {
        guard
            let file = Bundle.module.url(
                forResource: name, withExtension: "json", subdirectory: "Fixtures")
        else { throw SyntheticRefusal(status: 500, sentence: "There is no fixture \(name).json.") }
        return try Data(contentsOf: file)  // local file
    }

    private static func segments(_ path: String) -> [String] {
        path.split(separator: "/").map(String.init)
    }
}

/// An answer the synthetic server refuses to give, as the server itself refuses: with a sentence.
struct SyntheticRefusal: Error {
    let status: Int
    let sentence: String

    static func unanswered(_ request: APIRequest) -> SyntheticRefusal {
        SyntheticRefusal(
            status: 501,
            sentence: "Synthetic data has no answer to \(request.method) \(request.path).")
    }
}

extension APIAnswer {
    /// An answer with the tag a server's would have: the same body has the same tag.
    static func synthetic(_ body: Data, status: Int = 200) -> APIAnswer {
        let tag = SHA256.hash(data: body).prefix(16).map { byte in
            (byte < 16 ? "0" : "") + String(byte, radix: 16)
        }.joined()
        return APIAnswer(status: status, etag: tag, body: body)
    }

    static func synthetic(_ value: JSONValue) throws -> APIAnswer {
        synthetic(try Coding.encoder.encode(value))
    }
}
