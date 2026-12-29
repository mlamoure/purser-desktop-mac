import Foundation

/// What the AI said about one transaction, in the web's words (`lib/categorize.ts`).
public struct CategoryAnswer: Decodable, Hashable, Sendable {
    let transactionID: String
    /// Of the row that carries the category now, where the asked one was replaced.
    let currentID: String?
    let outcome: String
    let newCategory: String?
    let oldCategory: String?
    let category: String?
    let suggestedCategory: String?
    /// From 0 to 1.
    let confidence: Decimal?
    let threshold: Decimal?
    let reason: String?

    enum CodingKeys: String, CodingKey {
        case outcome, category, confidence, threshold, reason
        case transactionID = "transaction_id"
        case currentID = "current_id"
        case newCategory = "new_category"
        case oldCategory = "old_category"
        case suggestedCategory = "suggested_category"
    }

    /// The row that has the answer.
    var row: String { currentID ?? transactionID }

    /// The answer in a sentence. An outcome a later server adds shows its reason.
    public func words(_ names: PathNames, moneyIn: Bool, values: Values) -> String {
        func name(_ value: String?) -> String { names.category(value, moneyIn: moneyIn) }
        let sure = confidence.map(values.percent(ofOne:))
        let howSure = sure.map { " (\($0) sure)" } ?? ""
        switch outcome {
        case "changed":
            return "AI chose \(name(newCategory))\(howSure). It was \(name(oldCategory))."
        case "unchanged": return "AI agrees with \(name(category))\(howSure). Nothing changed."
        case "transfer": return "AI identified a possible transfer. Category unchanged."
        case "below_confidence":
            let needed = threshold.map { " and needs \(values.percent(ofOne: $0))" } ?? ""
            return
                "AI suggested \(name(suggestedCategory)) but was \(sure ?? "not") sure\(needed). "
                + "Nothing changed."
        case "no_answer": return "AI gave no usable answer. Nothing changed."
        case "refused":
            return "AI suggested \(name(suggestedCategory)), which this transaction cannot take: "
                + "\(Self.unstopped(reason ?? "it was refused")). Nothing changed."
        case "skipped":
            let why = reason ?? "it does not apply to this transaction"
            return "Not sent to the AI: \(Self.unstopped(why))."
        case "not_asked":
            return "Not asked: \(Self.unstopped(reason ?? "the provider failed"))."
        default: return reason ?? Values.plainWords(outcome)
        }
    }

    /// Some of the server's reasons end in a full stop of their own.
    private static func unstopped(_ reason: String) -> String {
        reason.hasSuffix(".") ? String(reason.dropLast()) : reason
    }
}

/// The answer of `POST /categorize/ask`.
public struct CategoryAskResult: Decodable, Hashable, Sendable {
    let asked: Int
    let counts: [String: Int]
    let results: [CategoryAnswer]
    let providerError: String?

    enum CodingKeys: String, CodingKey {
        case asked, counts, results
        case providerError = "provider_error"
    }

    private static let phrases = [
        ("changed", "changed"), ("unchanged", "already right"),
        ("transfer", "possible transfers"), ("below_confidence", "not sure enough"),
        ("no_answer", "no usable answer"), ("refused", "could not take the answer"),
        ("skipped", "not sent"), ("not_asked", "not asked"),
    ]

    /// `Asked the AI about 3 transactions: 2 changed, 1 not sure enough.`
    public var summary: String {
        let parts = Self.phrases.compactMap { outcome, phrase in
            counts[outcome].flatMap { $0 > 0 ? "\($0) \(phrase)" : nil }
        }
        let list = parts.isEmpty ? "" : ": \(parts.joined(separator: ", "))"
        let failed = providerError.map { " The provider failed (\($0))." } ?? ""
        return
            "Asked the AI about \(asked) \(asked == 1 ? "transaction" : "transactions")\(list).\(failed)"
    }

    /// The rows that carry a changed category now, by the ones that were asked about.
    var replaced: [String: String] {
        Dictionary(
            results.filter { $0.row != $0.transactionID }.map { ($0.transactionID, $0.row) },
            uniquingKeysWith: { $1 })
    }
}

/// Sends transactions to the AI model the person set up, and keeps what it answered for the rows.
@MainActor @Observable public final class CategoryAsker {
    /// The most transactions of one request.
    public static let most = 100
    public static let help =
        "Send these transactions to the AI model you set up to choose their categories, whether "
        + "or not they have one. The payee, bank text and amount of each are sent to it."

    /// A provider is chosen in Settings. Nil until that is read.
    public private(set) var isConfigured: Bool?
    public private(set) var isAsking = false
    /// What became of the last request, in a sentence.
    public private(set) var summary: String?
    /// By the row that has the category now.
    public private(set) var answers: [String: CategoryAnswer] = [:]

    @ObservationIgnored private let client: PurserClient
    @ObservationIgnored private let reads: Reads
    @ObservationIgnored private var watch: Watch?

    init(client: PurserClient, reads: Reads) {
        self.client = client
        self.reads = reads
    }

    func start() {
        struct Status: Decodable, Sendable { let configured: Bool }
        guard watch == nil else { return }
        watch = reads.watch(.get("/categorize/status"), as: Status.self) { [weak self] in
            if let status = try? $0.get() { self?.isConfigured = status.configured }
        }
    }

    func pause() { watch?.pause() }
    func resume() { watch?.resume() }

    /// What a selection of more rows than one request takes is told.
    public static func limit(of count: Int) -> String? {
        count > most
            ? "The first \(most) of these \(count.formatted()) transactions are sent to the AI."
            : nil
    }

    /// The request for these rows, in their order.
    static func request(_ ids: [String]) -> APIRequest {
        .json(
            "POST", "/categorize/ask",
            [
                "transaction_ids": .array(ids.prefix(most).map { .string($0) }),
                "dry_run": false,
            ])
    }

    /// Asks once; a second time while the first is on its way does nothing. Answers which rows
    /// were replaced by new ones.
    @discardableResult
    public func ask(_ ids: [String]) async throws -> [String: String] {
        guard !isAsking, !ids.isEmpty else { return [:] }
        isAsking = true
        defer { isAsking = false }
        let result = try await client.write(Self.request(ids)).decode(CategoryAskResult.self)
        answers = Dictionary(result.results.map { ($0.row, $0) }, uniquingKeysWith: { $1 })
        summary = result.summary
        reads.refresh("/transactions", "/transactions/selection", "/attention/summary")
        return result.replaced
    }

    /// The rows are of another list.
    public func forget() {
        answers = [:]
        summary = nil
    }
}
