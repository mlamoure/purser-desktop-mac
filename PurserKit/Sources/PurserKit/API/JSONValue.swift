import Foundation

/// Any JSON. A write uses it where "leave alone" and "clear" differ: a key that is missing leaves
/// the field alone, and an explicit `.null` clears it. A generated type cannot say the second.
public enum JSONValue: Hashable, Sendable {
    case null
    case bool(Bool)
    /// Exact. There is no literal with a decimal point, because Swift would build it from a
    /// `Double`. Amounts are strings.
    case number(Decimal)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    /// The value as JSON would hold it, a generated type for example.
    public init(encoding value: some Encodable) throws {
        self = try Coding.decoder.decode(JSONValue.self, from: Coding.encoder.encode(value))
    }

    /// The value as a type of the app's, a generated one for example.
    func decode<T: Decodable>(_ type: T.Type) throws -> T {
        try Coding.decoder.decode(type, from: Coding.encoder.encode(self))
    }

    /// The value under a key of an object. Nil when the key is missing or this is no object.
    public subscript(key: String) -> JSONValue? {
        if case .object(let members) = self { members[key] } else { nil }
    }
}

extension JSONValue: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode(Decimal.self) {
            self = .number(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}

extension JSONValue: ExpressibleByNilLiteral, ExpressibleByBooleanLiteral,
    ExpressibleByIntegerLiteral, ExpressibleByStringLiteral, ExpressibleByArrayLiteral,
    ExpressibleByDictionaryLiteral
{
    public init(nilLiteral: ()) { self = .null }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(integerLiteral value: Int) { self = .number(Decimal(value)) }
    public init(stringLiteral value: String) { self = .string(value) }
    public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JSONValue)...) {
        self = .object(Dictionary(elements) { _, last in last })
    }
}
