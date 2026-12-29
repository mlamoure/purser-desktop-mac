import Foundation
import HTTPTypes
import OpenAPIRuntime
import PurserAPI

/// The server's API over any backend: typed calls through `api`, or a request of one's own.
///
///     let accounts = try await purser.call { try await $0.listAccounts().ok.body.json }
///     try await purser.write(.json("PATCH", "/accounts/\(id)", ["min_balance": .null]))
public struct PurserClient: Sendable {
    /// The generated client. On its own it wraps every error in a `ClientError`; `call` does not.
    public let api: Client
    private let backend: any PurserBackend

    public init(_ backend: any PurserBackend) {
        self.backend = backend
        api = Client(
            // The backend knows the server's address. This one is never used.
            serverURL: URL(filePath: "/"),
            configuration: Configuration(dateTranscoder: Timestamps()),
            transport: BackendTransport(backend: backend))
    }

    /// Runs typed calls and throws a `PurserError` when one fails.
    public func call<T>(
        isolation: isolated (any Actor)? = #isolation, _ work: (Client) async throws -> T
    ) async throws -> T {
        do {
            return try await work(api)
        } catch {
            throw PurserError(thrown: error) ?? CancellationError()
        }
    }

    public func get<T: Decodable>(_ request: APIRequest, as type: T.Type) async throws -> T {
        try await accepted(request).decode(type)
    }

    /// Sends a request and throws when the server refuses it.
    @discardableResult
    public func write(_ request: APIRequest) async throws -> APIAnswer {
        try await accepted(request)
    }

    private func accepted(_ request: APIRequest) async throws -> APIAnswer {
        let answer = try await send(request)
        if let refusal = PurserError(answer) { throw refusal }
        return answer
    }

    /// Sends a request and returns the answer even when it is a refusal, for the few that carry
    /// more than a code and a sentence (`detail.plan_hash`, `detail.item`).
    public func send(_ request: APIRequest) async throws -> APIAnswer {
        try await backend.send(request)
    }
}

/// Carries the generated client's calls over a `PurserBackend`. A refusal is thrown here, so it is
/// a `PurserError` however the call was made.
struct BackendTransport: ClientTransport {
    let backend: any PurserBackend

    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        let answer = try await backend.send(try await APIRequest(request, body: body))
        if let refusal = PurserError(answer) { throw refusal }
        var response = HTTPResponse(status: .init(code: answer.status))
        response.headerFields[.contentType] = answer.contentType
        return (response, HTTPBody(answer.body))
    }
}

extension APIRequest {
    /// The same request the app would write by hand, so a backend sees one form of each.
    init(_ request: HTTPRequest, body: HTTPBody?) async throws {
        let target = URLComponents(string: request.path ?? "/")
        self.init(
            method: request.method.rawValue,
            path: target?.percentEncodedPath ?? "/",
            query: (target?.queryItems ?? []).map { ($0.name, $0.value ?? "") },
            body: try await Self.body(body, contentType: request.headerFields[.contentType]))
    }

    private static func body(_ body: HTTPBody?, contentType: String?) async throws -> Body? {
        guard let body else { return nil }
        let data = try await Data(collecting: body, upTo: .max)
        guard let contentType, !contentType.hasPrefix("application/json") else {
            return .json(try Coding.decoder.decode(JSONValue.self, from: data))
        }
        return .data(data, contentType: contentType)
    }
}
