import Foundation
import OpenAPIRuntime

/// How this app reads and writes the server's JSON, by the generated client and by hand alike.
enum Coding {
    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            try Timestamps().decode(decoder.singleValueContainer().decode(String.self))
        }
        return decoder
    }()

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(Timestamps().encode(date))
        }
        return encoder
    }()
}

/// The server's timestamps. It writes fractional seconds only when there are any.
struct Timestamps: DateTranscoder {
    private static let whole = Date.ISO8601FormatStyle()
    private static let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    func encode(_ date: Date) -> String { Self.fractional.format(date) }

    func decode(_ text: String) throws -> Date {
        if let date = (try? Self.fractional.parse(text)) ?? (try? Self.whole.parse(text)) {
            return date
        }
        throw DecodingError.dataCorrupted(
            .init(codingPath: [], debugDescription: "not a timestamp"))
    }
}
