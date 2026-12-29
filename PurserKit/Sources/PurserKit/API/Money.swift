import Foundation

/// An amount as the server sends it: a decimal string, kept exactly as it came.
///
/// Every `Money` has an exact `Decimal`, built from the string and never from a binary float. Two
/// amounts are equal when their values are: `5` and `5.0000` are the same money.
public struct Money: Sendable {
    /// The server's own string, such as `-83.1200`.
    public let string: String
    public let decimal: Decimal
    public let isNegative: Bool
    // The value without its sign, and without zeros that add nothing. Whole is empty below one.
    private let whole: String
    private let fraction: String

    /// Takes `-83.1200`, `3100`, `+0.5`. Nil for anything else (an exponent, a separator, no
    /// digits) and for a number with more digits than `Decimal` holds exactly.
    public init?(_ string: String) {
        let text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        let unsigned = text.first == "-" || text.first == "+" ? text.dropFirst() : text[...]
        let parts = unsigned.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let written = parts.joined()
        guard !written.isEmpty, written.utf8.allSatisfy({ (0x30...0x39).contains($0) }) else {
            return nil
        }
        whole = String(parts[0].drop { $0 == "0" })
        let digits = parts.count == 2 ? parts[1] : ""
        fraction = String(
            digits.prefix(digits.count - digits.reversed().prefix { $0 == "0" }.count))
        isNegative = text.first == "-" && !(whole.isEmpty && fraction.isEmpty)
        guard whole.count + fraction.count <= Self.exactDigits,
            let size = Decimal(
                string: "\(whole.isEmpty ? "0" : whole).\(fraction.isEmpty ? "0" : fraction)",
                locale: Locale(identifier: "en_US_POSIX"))
        else { return nil }
        decimal = isNegative ? -size : size
        self.string = text
    }

    /// The most digits every `Decimal` can hold. The server's amounts have twenty.
    private static let exactDigits = 38

    public var isZero: Bool { whole.isEmpty && fraction.isEmpty }

    /// The same size with the other sign, its decimal places kept. Zero stays zero.
    public var negated: Money {
        let unsigned = string.drop { $0 == "-" || $0 == "+" }
        return Money(isZero || isNegative ? String(unsigned) : "-\(unsigned)") ?? self
    }

    /// Rounded to `places` decimal places, half away from zero, and written with all of them.
    public func rounded(to places: Int) -> Money {
        var exact = decimal
        var result = Decimal()
        NSDecimalRound(&result, &exact, places, .plain)
        let parts = result.description.split(separator: ".")
        let digits = parts.count == 2 ? String(parts[1]) : ""
        let padding = String(repeating: "0", count: max(0, places - digits.count))
        return Money(places > 0 ? "\(parts[0]).\(digits)\(padding)" : String(parts[0])) ?? self
    }
}

extension Money: Hashable, Comparable {
    public static func == (a: Money, b: Money) -> Bool {
        a.isNegative == b.isNegative && a.whole == b.whole && a.fraction == b.fraction
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(isNegative)
        hasher.combine(whole)
        hasher.combine(fraction)
    }

    public static func < (a: Money, b: Money) -> Bool {
        if a.isNegative != b.isNegative { return a.isNegative }
        return a.isNegative ? b.isSmaller(than: a) : a.isSmaller(than: b)
    }

    /// Compares sizes digit by digit, without the signs.
    private func isSmaller(than other: Money) -> Bool {
        if whole.count != other.whole.count { return whole.count < other.whole.count }
        return whole == other.whole ? fraction < other.fraction : whole < other.whole
    }
}

extension Money: Codable {
    /// Reads a JSON string only: a JSON number may have been through a binary float already.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let money = Money(try container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "not a decimal amount")
        }
        self = money
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(string)
    }
}
