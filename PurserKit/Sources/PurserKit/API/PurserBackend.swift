import Foundation

/// One call to the person's Purser server, before it has an address or a token.
public struct APIRequest: Hashable, Sendable {
    public enum Body: Hashable, Sendable {
        case json(JSONValue)
        /// Anything else, a file upload for example, with its content type.
        case data(Data, contentType: String)
    }

    public let method: String
    /// The path as it stands in the address, with any escapes it needs.
    public let path: String
    /// Names and values as they are meant, not escaped.
    public let query: [URLQueryItem]
    public let body: Body?

    public init(
        method: String, path: String, query: [(String, String)] = [], body: Body? = nil
    ) {
        self.method = method
        self.path = path
        self.query = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        self.body = body
    }

    public static func get(_ path: String, query: [(String, String)] = []) -> APIRequest {
        APIRequest(method: "GET", path: path, query: query)
    }

    public static func json(_ method: String, _ path: String, _ body: JSONValue) -> APIRequest {
        APIRequest(method: method, path: path, body: .json(body))
    }

    /// The path and query, escaped: what goes after the server's address.
    ///
    /// Foundation leaves `+` alone in a query, and the server reads that as a space, so this
    /// escapes everything but the characters no reader changes.
    public var target: String {
        // "%" stays: the path's own escapes are already in place.
        let escaped =
            path.addingPercentEncoding(withAllowedCharacters: Self.plain.union(["/", "%"])) ?? path
        if query.isEmpty { return escaped }
        let items = query.map { "\(Self.escape($0.name))=\(Self.escape($0.value ?? ""))" }
        return "\(escaped)?\(items.joined(separator: "&"))"
    }

    private static func escape(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: plain) ?? text
    }

    private static let plain = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// The body's bytes and content type, ready to send.
    public func encodedBody() throws -> (data: Data, contentType: String)? {
        switch body {
        case nil: nil
        case .json(let value): (try Coding.encoder.encode(value), "application/json")
        case .data(let data, let contentType): (data, contentType)
        }
    }
}

/// What the server answered, whatever the status.
public struct APIAnswer: Sendable {
    public let status: Int
    public let etag: String?
    public let body: Data
    public let contentType: String?
    /// The seconds to wait before asking again, from `Retry-After`.
    public let retryAfter: Int?

    public init(
        status: Int, etag: String? = nil, body: Data, contentType: String? = "application/json",
        retryAfter: Int? = nil
    ) {
        self.status = status
        self.etag = etag
        self.body = body
        self.contentType = contentType
        self.retryAfter = retryAfter
    }

    /// Reads the body as JSON. Throws `PurserError.unreadable` when it is something else.
    public func decode<T: Decodable>(_ type: T.Type) throws -> T {
        do {
            return try Coding.decoder.decode(type, from: body)
        } catch let error as DecodingError {
            throw PurserError(unreadable: error)
        }
    }
}

/// What carries a request to the server and brings the answer back.
public protocol PurserBackend: Sendable {
    /// Returns every answer the server gives, refusals included. Throws a `PurserError` when there
    /// is no answer, and `CancellationError` when the task was cancelled.
    func send(_ request: APIRequest) async throws -> APIAnswer
}
