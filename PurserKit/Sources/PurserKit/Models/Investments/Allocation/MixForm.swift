import Foundation
import Observation

/// Percentages of asset classes as a person types them, with their total. The total only checks
/// that they come to 100: the server keeps and measures them.
@MainActor @Observable public final class MixForm: Identifiable {
    public enum Subject: Hashable, Sendable {
        /// What a holding is made of, wherever it is held.
        case holding(ClassifiedHolding)
        /// The person's own mix for these accounts.
        case target(InvestmentScope, title: String)
    }

    public enum Choice: Hashable, Sendable {
        case all(AssetClass)
        case blend
    }

    public let subject: Subject
    /// There is a mix to clear.
    public let isStored: Bool
    /// What a holding is: all of one class, or a blend. A target is always a blend.
    public var choice: Choice?
    public var shares: [AssetClass: String]

    /// What stands before the decimals where the person is.
    @ObservationIgnored private let point: String
    @ObservationIgnored private let client: PurserClient
    @ObservationIgnored private let reads: Reads

    /// Those a holding can be all of. The rest are said as a blend.
    public static let whole: [AssetClass] = [.usStocks, .internationalStocks, .bonds, .cash]

    init(
        _ subject: Subject, stored: [AssetClass: String]?, values: Values, client: PurserClient,
        reads: Reads
    ) {
        let point = values.locale.decimalSeparator ?? "."
        self.subject = subject
        self.point = point
        self.client = client
        self.reads = reads
        isStored = stored != nil
        let named = (stored ?? [:]).filter { Money($0.value)?.isZero == false }
        shares = named.mapValues { Self.typed($0, point) }
        let whole = named.count == 1 ? named.keys.first(where: Self.whole.contains) : nil
        if case .target = subject {
            choice = .blend
        } else if stored != nil {
            choice = whole.map(Choice.all) ?? .blend
        }
    }

    /// `54.0000` as a person types it: `54`
    static func typed(_ text: String, _ point: String = ".") -> String {
        guard text.contains(".") else { return text }
        var short = text[...]
        while short.last == "0" { short.removeLast() }
        if short.last == "." { short.removeLast() }
        return String(short).replacing(".", with: point)
    }

    // MARK: The total

    /// A share as the server takes it, from digits with at most one decimal point of the person's
    /// region. Empty when nothing is typed, and nil when it is no number.
    static func plain(_ text: String, _ point: String = ".") -> String? {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard point == "." || !text.contains(".") else { return nil }
        let plain = text.replacing(point, with: ".")
        guard plain.isEmpty || plain.wholeMatch(of: /[0-9]+(\.[0-9]*)?|\.[0-9]+/) != nil else {
            return nil
        }
        return plain.hasPrefix(".") ? "0" + plain : plain
    }

    /// Nil when nothing is typed, or something that is no number.
    static func total(_ shares: some Collection<String>, _ point: String = ".") -> Decimal? {
        let plain = shares.map { Self.plain($0, point) }
        guard !plain.contains(nil) else { return nil }
        let amounts = plain.compactMap(\.self).filter { !$0.isEmpty }
            .compactMap { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) }
        return amounts.isEmpty ? nil : amounts.reduce(0, +)
    }

    private var total: Decimal? { Self.total(shares.values, point) }

    /// What stands in the field cannot be a percentage.
    public func isWrong(_ one: AssetClass) -> Bool {
        Self.plain(shares[one] ?? "", point) == nil
    }

    public var addsUp: Bool { total == 100 }

    /// There is an answer to save: the server takes no blend that is not 100%.
    public var isReady: Bool {
        switch choice {
        case .all: true
        case .blend: addsUp
        case nil: false
        }
    }

    /// `100.0%`, or `98.5%, not 100%`
    public func totalWords(_ values: Values) -> String {
        guard !shares.keys.contains(where: isWrong) else { return "Enter numbers only" }
        let words = (total ?? 0).formatted(
            Decimal.FormatStyle.Percent(locale: values.locale).scale(1)
                .precision(.fractionLength(1...10)))
        return total == nil || addsUp ? words : "\(words), not \(values.percent("100", places: 0))"
    }

    // MARK: Words

    public var title: String {
        switch subject {
        case .holding(let holding): "What does \(holding.symbol) hold?"
        case .target(_, let title): "Target for \(title)"
        }
    }

    public var detail: String? {
        switch subject {
        case .holding(let holding): holding.name == holding.symbol ? nil : holding.name
        case .target:
            "Your own mix for this scope, adding up to 100%. Allocation shows how far each class "
                + "is from it."
        }
    }

    // MARK: Saving

    /// A blend goes as it is typed.
    public func save() async throws {
        if case .all(let one) = choice { return try await send([one: "100"]) }
        let typed = shares.compactMapValues { Self.plain($0, point) }
        try await send(typed.filter { !$0.value.isEmpty })
    }

    public func clear() async throws { try await send(nil) }

    private func send(_ mix: [AssetClass: String]?) async throws {
        let shares = mix.map { mix in
            JSONValue.object(
                Dictionary(uniqueKeysWithValues: mix.map { ($0.rawValue, .string($1)) }))
        }
        switch subject {
        case .holding(let holding):
            _ = try await client.write(
                .json(
                    "PUT", "/investments/allocation/mix",
                    ["symbol": .string(holding.symbol), "mix": shares ?? .null]))
        case .target(let scope, _):
            var body: [String: JSONValue] = ["mix": shares ?? .null]
            switch scope {
            case .all: break
            case .group(let group): body["group"] = .string(group)
            case .account(let account): body["account_id"] = .string(account)
            }
            _ = try await client.write(
                .json("PUT", "/investments/allocation/target", .object(body)))
        }
        // Your target mix is a benchmark, and a breakdown by class counts each holding by its mix.
        reads.refresh(
            "/investments/allocation", "/investments/allocation/history",
            "/investments/performance", "/holdings/portfolio")
    }
}
