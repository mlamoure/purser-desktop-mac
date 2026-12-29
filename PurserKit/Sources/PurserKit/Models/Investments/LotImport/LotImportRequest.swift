import Foundation

/// A figure of a lot that a column of the file can hold, by the server's name for it.
public enum LotField: String, CaseIterable, Sendable {
    case symbol
    case acquired = "acquired_on"
    case shares = "quantity"
    case cost = "cost_basis"
    case costPerShare = "basis_per_share"
    case sold = "sold_on"
    case proceeds, term
    case washSale = "wash_sale_adjustment"
    case lotID = "external_ref"
    case plan, acquisition

    public var title: String {
        switch self {
        case .symbol: "Symbol"
        case .acquired: "Acquired"
        case .shares: "Shares"
        case .cost: "Total cost"
        case .costPerShare: "Cost per share"
        case .sold: "Sold"
        case .proceeds: "Proceeds"
        case .term: "Term"
        case .washSale: "Wash sale"
        case .lotID: "Lot ID"
        case .plan: "Plan"
        case .acquisition: "Acquisition"
        }
    }

    /// `Symbol, Acquired and Shares`
    static func list(_ fields: [String]) -> String {
        let names = fields.map { LotField(rawValue: $0)?.title ?? $0 }
        guard let last = names.last, names.count > 1 else { return names.joined() }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }
}

/// How dates with slashes are read.
public enum LotDateOrder: String, CaseIterable, Sendable {
    /// The server reads the order from the file.
    case detect
    case monthFirst = "mdy"
    case dayFirst = "dmy"

    public var title: String {
        switch self {
        case .detect: "Detect"
        case .monthFirst: "MM/DD/YYYY"
        case .dayFirst: "DD/MM/YYYY"
        }
    }
}

/// Everything one import of lots is made of. The preview and the import send the same.
struct LotImportRequest: Hashable, Sendable {
    /// The file's text.
    var content = ""
    var dates = LotDateOrder.detect
    /// Nil for the server's today.
    var asOf: LedgerDay?
    /// The file has some of the lots only: one it does not name has not been sold.
    var isPartial = false
    /// Only the columns that differ from those the server finds.
    var columns: [String: String]?
    /// Of every row, for a file of one holding.
    var symbol = ""

    /// What was chosen, and nothing that was not.
    var body: [String: JSONValue] {
        var body: [String: JSONValue] = [
            "content": .string(content), "basis_policy": "keep",
        ]
        if dates != .detect { body["date_format"] = .string(dates.rawValue) }
        if let asOf { body["as_of"] = .string(asOf.iso) }
        if isPartial { body["completeness"] = "partial" }
        if let columns { body["column_map"] = .object(columns.mapValues(JSONValue.string)) }
        if !symbol.isEmpty { body["symbol"] = .string(symbol) }
        return body
    }

    /// Asks what the import would do. It writes nothing.
    func preview(into account: String) throws -> APIRequest {
        try call(account, ["dry_run": true, "skip_conflicts": false])
    }

    /// Writes what the preview with this hash said, or nothing if that has changed.
    func commit(
        into account: String, hash: String, skippingRefused: Bool
    ) throws -> APIRequest {
        try call(
            account,
            [
                "dry_run": false, "expect_hash": .string(hash),
                "skip_conflicts": .bool(skippingRefused),
            ])
    }

    private func call(_ account: String, _ how: [String: JSONValue]) throws -> APIRequest {
        // As data and not as `.json`, which has a minute: a file may take the server longer.
        APIRequest(
            method: "POST", path: "/accounts/\(account)/lot-imports",
            body: .data(
                try Coding.encoder.encode(JSONValue.object(body.merging(how) { $1 })),
                contentType: "application/json"))
    }
}

/// The columns of a file, as far as the server could read them.
struct LotFileColumns: Hashable, Sendable {
    let missing: [String]
    let columns: [String]
    let detected: [String: String]
}

/// Why the server could not read a file.
enum LotImportProblem: Hashable, Sendable {
    case columns(LotFileColumns)
    case dates
    case message(String)

    /// From an answer that is no success.
    init(_ answer: APIAnswer) {
        let detail = (try? answer.decode(JSONValue.self))?["detail"]
        func words(_ name: String) -> [String] {
            detail?[name]?.elements.compactMap(\.stringValue) ?? []
        }
        switch detail?["code"]?.stringValue {
        case "columns_not_found":
            var detected: [String: String] = [:]
            if case .object(let members) = detail?["detected"] {
                detected = members.compactMapValues(\.stringValue)
            }
            self = .columns(
                LotFileColumns(
                    missing: words("missing"), columns: words("columns"), detected: detected))
        case "date_order_unknown": self = .dates
        default:
            guard let error = PurserError(answer) else {
                self = .message("Something went wrong. Try again.")
                return
            }
            if case .refused(_, "unreadable_file", let message, _, _) = error {
                self = .message(Self.place(message) ?? ErrorWords(error).sentence)
            } else {
                self = .message(ErrorWords(error).sentence)
            }
        }
    }

    /// `row 2, column 'Quantity': invalid amount` is `Row 2, Quantity: invalid amount`.
    static func place(_ message: String) -> String? {
        guard
            let found = message.wholeMatch(
                of: /row (?<row>\d+)(?:, column '(?<column>[^']*)')?: (?<rest>.*)/
                    .dotMatchesNewlines())
        else { return nil }
        let column = found.column.map { ", \($0)" } ?? ""
        return "Row \(found.row)\(column): \(found.rest)"
    }

    static let pickDates = "Pick the date order: MM/DD or DD/MM."
}
