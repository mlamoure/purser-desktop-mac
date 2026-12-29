import Foundation
import PurserAPI

/// Every change that a loan's and a property's page makes on the server.
@MainActor public struct LoanPropertyWriter {
    public let account: String
    private let client: PurserClient
    private let reads: Reads

    /// Nil without a server.
    public init?(account: String, session: AppSession) {
        guard let client = session.client, let reads = session.reads else { return nil }
        self.init(account: account, client: client, reads: reads)
    }

    init(account: String, client: PurserClient, reads: Reads) {
        self.account = account
        self.client = client
        self.reads = reads
    }

    private var path: String { "/accounts/\(account)" }

    // MARK: What a sheet starts with

    /// The account as it is now.
    public func settings() async throws -> AccountSettings {
        try await client.get(.get(path), as: AccountSettings.self)
    }

    public func property() async throws -> PropertyAccount {
        try await client.get(.get(path), as: PropertyAccount.self)
    }

    public func terms() async throws -> LoanTerms? {
        try await client.get(.get("\(path)/loan-terms"), as: LoanTerms?.self)
    }

    /// The expense categories, which are the ones that a loan's interest can go to.
    public func interestCategories() async throws -> InterestCategories {
        let all = try await client.get(.get("/categories"), as: JSONValue.self).elements
        return try InterestCategories(all.filter { $0["type"] == "category_expense" })
    }

    // MARK: Values

    public func record(_ record: ValueRecord) async throws -> ValueRecord.Answer {
        try await write(.json("POST", "\(path)/reconcile", record.body))
            .decode(ValueRecord.Answer.self)
    }

    public func record(_ change: ValueChange) async throws -> ValueChange.Answer {
        try await write(.json("POST", "\(path)/value-changes", change.body))
            .decode(ValueChange.Answer.self)
    }

    public func save(_ details: PropertyDetails) async throws {
        try await write(.json("PATCH", path, details.body))
    }

    /// What disposing of it would do. Nothing is written.
    public func preview(_ disposal: Disposal) async throws -> Disposal.Answer {
        try await client.write(.json("POST", "\(path)/dispose", disposal.body(dryRun: true)))
            .decode(Disposal.Answer.self)
    }

    public func dispose(_ disposal: Disposal) async throws -> Disposal.Answer {
        try await write(.json("POST", "\(path)/dispose", disposal.body(dryRun: false)))
            .decode(Disposal.Answer.self)
    }

    // MARK: Terms

    public func save(_ terms: LoanTermsDraft, values: Values) async throws {
        try await write(.json("PUT", "\(path)/loan-terms", terms.body(values)))
    }

    /// The rate changes go with them.
    public func deleteTerms() async throws {
        try await write(APIRequest(method: "DELETE", path: "\(path)/loan-terms"))
    }

    public func save(_ rate: LoanRateDraft, values: Values) async throws {
        try await write(.json("POST", "\(path)/loan-terms/rates", rate.body(values)))
    }

    public func deleteRate(from day: LedgerDay) async throws {
        try await write(
            APIRequest(
                method: "DELETE", path: "\(path)/loan-terms/rates",
                query: [("effective_on", day.iso)]))
    }

    /// What the server's framework puts before the server's own sentence.
    private static let framework = "Value error, "

    // MARK: What a property secures

    /// Links a loan to this property, or takes the link away.
    public func setSecured(_ isSecured: Bool, loan: String) async throws {
        try await write(
            .json(
                "PATCH", "/accounts/\(loan)",
                ["secured_by_id": isSecured ? .string(account) : .null]), also: loan)
    }

    /// Whatever became of the change, the pages read again: an answer that was lost on the way
    /// may have been a yes.
    @discardableResult private func write(_ request: APIRequest, also other: String? = nil)
        async throws -> APIAnswer
    {
        defer {
            for account in [account, other].compactMap(\.self) {
                let path = "/accounts/\(account)"
                reads.refresh(
                    path, "\(path)/charts/balance", "\(path)/loan-terms", "\(path)/payoff",
                    "\(path)/equity")
            }
            reads.refresh(
                "/accounts", "/charts/net-worth", "/transactions", "/attention/summary")
        }
        do {
            return try await client.write(request)
        } catch PurserError.refused(let status, let code, let message, let wait, let resolution)
            where message.hasPrefix(Self.framework)
        {
            throw PurserError.refused(
                status: status, code: code,
                message: String(message.dropFirst(Self.framework.count)), retryAfter: wait,
                resolution: resolution)
        }
    }
}

/// The terms name a category by its number; a person sees its name and types it.
public struct InterestCategories: Sendable {
    public let list: CategoryList
    private let paths: [String: String]

    init(_ categories: [JSONValue]) throws {
        list = CategoryList(
            categories: try categories.map { try $0.decode(Components.Schemas.AccountOut.self) },
            accounts: [], account: nil)
        paths = Dictionary(
            categories.compactMap { category in
                category["path"]?.stringValue.map { (category["id"]?.stringValue ?? "", $0) }
            }
        ) { $1 }
    }

    /// Nil for one that is no expense category any more.
    public func path(of number: String?) -> String? { number.flatMap { paths[$0] } }
    public func number(of path: String?) -> String? {
        path.flatMap { path in paths.first { $0.value == path }?.key }
    }
}
