import Foundation

@testable import PurserKit

/// Makes synthetic answers from the server's own `api/openapi.json`, as it was before the
/// generator's preparation, so a mistake in the preparation shows as an answer that cannot be read.
struct ServerSchema {
    enum Fill {
        /// Every field has a value.
        case full
        /// Only what the server always sends, and null wherever null is allowed.
        case sparse
        /// What a later server may send: every value from a fixed list is one this release does not
        /// know, and every object has a field it does not know.
        case newer
    }

    static let unknown = "not_known_yet"

    static let repository = (0..<4).reduce(URL(filePath: #filePath)) { url, _ in
        url.deletingLastPathComponent()
    }

    private let document: JSONValue

    init() throws {
        let file = Self.repository.appending(path: "api/openapi.json")
        document = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: file))
    }

    /// The body of a successful GET.
    func answer(_ path: String, _ fill: Fill) throws -> Data {
        let schema = document["paths"]?[path]?["get"]?["responses"]?["200"]?["content"]?[
            "application/json"]?["schema"]
        guard let schema else { throw CocoaError(.keyValueValidation) }
        return try JSONEncoder().encode(sample(schema, fill, inside: []))
    }

    private func sample(_ schema: JSONValue, _ fill: Fill, inside: [String]) -> JSONValue {
        if case .string(let reference)? = schema["$ref"] {
            let name = String(reference.split(separator: "/").last ?? "")
            guard let target = document["components"]?["schemas"]?[name] else { return .null }
            return sample(target, fill, inside: inside + [name])
        }
        if let value = schema["const"] ?? schema["enum"]?.first {
            guard fill == .newer, case .string = value else { return value }
            return .string(Self.unknown)
        }
        for key in ["anyOf", "oneOf"] {
            guard case .array(let options)? = schema[key] else { continue }
            let nothing = options.contains(["type": "null"])
            if nothing, fill == .sparse || isRepeated(options, inside) { return .null }
            return sample(options[0], fill, inside: inside)
        }
        if case .array(let positions)? = schema["prefixItems"] {
            return .array(positions.map { sample($0, fill, inside: inside) })
        }
        guard case .string(let type)? = schema["type"] else { return "anything" }
        switch type {
        case "object": return object(schema, fill, inside: inside)
        case "array":
            guard let items = schema["items"], !isRepeated([items], inside) else { return [] }
            return [sample(items, fill, inside: inside)]
        case "integer": return 3
        case "number": return .number(Decimal(string: "0.75") ?? 0)
        case "boolean": return true
        case "null": return .null
        default: return string(schema)
        }
    }

    private func object(_ schema: JSONValue, _ fill: Fill, inside: [String]) -> JSONValue {
        var members: [String: JSONValue] = [:]
        if case .object(let properties)? = schema["properties"] {
            var required: Set<JSONValue> = []
            if case .array(let names)? = schema["required"] { required = Set(names) }
            for (name, property) in properties
            where fill != .sparse || required.contains(.string(name)) {
                members[name] = sample(property, fill, inside: inside)
            }
        }
        if let values = schema["additionalProperties"], case .object = values, fill != .sparse {
            members["example"] = sample(values, fill, inside: inside)
        } else if fill == .newer {
            members["added_later"] = ["a": [1, nil]]
        }
        return .object(members)
    }

    private func string(_ schema: JSONValue) -> JSONValue {
        switch schema["format"] {
        case "date": "2026-12-13"
        case "date-time": "2026-12-13T08:30:00.123456Z"
        case "uuid": "5b0c1f9e-2d0a-4c55-9a71-3f0f6c1e8a01"
        case "email": "person@example.com"
        default: "-83.1200"
        }
    }

    /// Whether an option leads back into a schema being filled already.
    private func isRepeated(_ options: [JSONValue], _ inside: [String]) -> Bool {
        options.contains { option in
            guard case .string(let reference)? = option["$ref"] else { return false }
            return inside.contains(String(reference.split(separator: "/").last ?? ""))
        }
    }
}

extension JSONValue {
    fileprivate var first: JSONValue? {
        if case .array(let values) = self { values.first } else { nil }
    }
}
