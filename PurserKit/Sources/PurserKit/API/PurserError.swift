import Foundation
import OpenAPIRuntime

/// Why a call to the server gave nothing the app can use. Every call throws this or
/// `CancellationError`.
public enum PurserError: Error, Equatable {
    /// No answer: the server is down, the address is wrong, or the network is.
    case unreachable(String)
    /// macOS keeps this app off the local network.
    case localNetworkDenied
    /// The Mac does not trust the server's certificate.
    case untrusted(String)
    /// The pinned authority is not in the server's chain (DESIGN.md §3). Never accepted silently.
    case identityChanged(pinned: String, presented: String?)
    /// The server no longer accepts this sign-in.
    case signedOut(String)
    /// The server answered and said no. `message` is in the server's words, empty when it gave
    /// none; `code` is its stable name for the refusal; `retryAfter` is in seconds; `resolution` is
    /// what became of a row that is no longer open, as a 409 tells it.
    case refused(
        status: Int, code: String?, message: String, retryAfter: Int?, resolution: JSONValue? = nil)
    /// An answer this app cannot read. Says where, never what the answer held.
    case unreadable(String)
}

extension PurserError {
    /// The refusal in an answer. Nil when the answer is a success.
    public init?(_ answer: APIAnswer) {
        if (200..<300).contains(answer.status) { return nil }
        let (code, message, resolution) = Self.detail(in: answer.body)
        self =
            answer.status == 401
            ? .signedOut(message)
            : .refused(
                status: answer.status, code: code, message: message, retryAfter: answer.retryAfter,
                resolution: resolution)
    }

    /// The server's `detail`: a sentence, a list of field problems, or a code with a sentence.
    private static func detail(in body: Data) -> (
        code: String?, message: String, resolution: JSONValue?
    ) {
        guard let answer = try? Coding.decoder.decode(JSONValue.self, from: body) else {
            // Bare words may be the server's own. A page of markup is a proxy's.
            let words = String(decoding: body, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (nil, words.hasPrefix("<") ? "" : words, nil)
        }
        switch answer["detail"] ?? answer {
        case .string(let sentence):
            return (nil, sentence, nil)
        case .array(let problems):
            return (nil, problems.compactMap { $0["msg"]?.text }.joined(separator: "; "), nil)
        case let detail:
            let resolution = detail["resolution"].flatMap { $0 == .null ? nil : $0 }
            return (detail["code"]?.text, detail["message"]?.text ?? "", resolution)
        }
    }

    /// The one error behind whatever a call threw. Nil when the call was cancelled, which is no
    /// failure to report.
    init?(thrown error: any Error) {
        switch error {
        case is CancellationError: return nil
        case let error as PurserError: self = error
        case let error as ClientError: self.init(thrown: error.underlyingError)
        case let error as DecodingError: self.init(unreadable: error)
        // The error's own text can hold the whole answer, so only its type is kept.
        default: self = .unreadable("unexpected \(type(of: error))")
        }
    }

    init(unreadable error: DecodingError) {
        let problem: String
        var path: [any CodingKey] = []
        switch error {
        case .typeMismatch(let type, let context):
            problem = "not \(type)"
            path = context.codingPath
        case .valueNotFound(let type, let context):
            problem = "no \(type)"
            path = context.codingPath
        case .keyNotFound(let key, let context):
            problem = "no \(key.stringValue)"
            path = context.codingPath
        case .dataCorrupted(let context):
            problem = "not valid"
            path = context.codingPath
        @unknown default:
            problem = "not valid"
        }
        let place = path.map { key in key.intValue.map { "\($0)" } ?? key.stringValue }
        self = .unreadable("\((["answer"] + place).joined(separator: ".")): \(problem)")
    }
}

extension JSONValue {
    fileprivate var text: String? {
        if case .string(let text) = self { text } else { nil }
    }
}
