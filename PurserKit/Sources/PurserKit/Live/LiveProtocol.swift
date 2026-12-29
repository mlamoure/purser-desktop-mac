import Foundation
import os

/// The `/live` protocol: its limits and delays, the frames, and what a close code means. Nothing
/// here talks to anyone; `LiveDriver` does.
enum LiveProtocol {
    static let path = "/live"
    /// The server's limit on one frame from the app.
    static let maximumFrame = 16 * 1024
    /// The reads one socket may hold when `ready` does not say.
    static let maximumReads = 200
    /// The server ignores an `auth` frame that comes sooner than this after the last one.
    static let authSpacing = Duration.seconds(2)
    /// From starting to connect until `ready`.
    static let openingLimit = Duration.seconds(20)
    static let pollInterval = Duration.seconds(30)
    /// How long a page that has nothing to show waits for the socket before it reads over REST.
    static let emptyLimit = Duration.seconds(2)
    /// How long the socket may take to answer a read before it is read over REST.
    static let answerLimit = Duration.seconds(15)
    /// The least wait after the server refused a frame of ours.
    static let rejectedDelay = Duration.seconds(30)
    /// Gathers the notices of one write before the reads outside the socket are read again.
    static let noticeDelay = Duration.milliseconds(250)
}

extension Log {
    /// Close codes and statuses, never what was read or an address.
    static let live = Logger(subsystem: "io.github.mlamoure.Purser", category: "live")
}

/// What the app sends.
enum ClientFrame {
    case auth(token: String)
    case subscribe(id: String, APIRequest, etag: String?)
    case unsubscribe(id: String)

    var text: String {
        let frame: JSONValue
        switch self {
        case .auth(let token):
            frame = ["type": "auth", "token": .string(token)]
        case .subscribe(let id, let request, let etag):
            var members: [String: JSONValue] = [
                "type": "subscribe", "id": .string(id),
                // Escaped, as in the address of the same read over REST.
                "path": .string(APIRequest.get(request.path).target),
                "query": .object(Self.query(request)),
            ]
            if let etag { members["etag"] = .string(etag) }
            frame = .object(members)
        case .unsubscribe(let id):
            frame = ["type": "unsubscribe", "id": .string(id)]
        }
        // Strings alone always encode.
        return (try? Coding.encoder.encode(frame)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// A name that repeats becomes a list, in order.
    private static func query(_ request: APIRequest) -> [String: JSONValue] {
        Dictionary(grouping: request.query, by: \.name).mapValues { items in
            let values = items.map { JSONValue.string($0.value ?? "") }
            return values.count == 1 ? values[0] : .array(values)
        }
    }
}

/// What the server sends.
enum ServerFrame: Equatable, Sendable {
    /// Signed in. After a later `auth` there is no limit in it.
    case ready(maximumReads: Int?)
    /// `snapshot` and `update` alike: what the REST read returns, a refusal included.
    case answer(id: String, etag: String, Reading)
    /// The copy with this tag is still current.
    case unchanged(id: String, etag: String)
    /// The app is too far behind: ask again for these.
    case refetch(ids: [String])
    /// Without an `id` it is about an `auth` frame.
    case error(id: String?, code: String)
    case authRequired
    case changed(Changed)
    /// A newer server's frame.
    case unknown

    /// The rows a write changed, by type and ID only.
    struct Changed: Equatable, Sendable {
        var rows: [ChangedRow] = []
        /// Too many rows to name.
        var isBulk = false
        /// Written by an agent at work on a request.
        var isByAgent = false
    }

    /// Nil when the text is no frame.
    init?(_ text: String) {
        struct Fields: Decodable {
            struct Row: Decodable {
                let type: String
                let id: String
            }
            let type: String
            let id: String?
            let etag: String?
            let status: Int?
            let ids: [String]?
            let code: String?
            let maximumReads: Int?
            let entities: [Row]?
            let bulk: Bool?
            let requests: [String]?

            enum CodingKeys: String, CodingKey {
                case type, id, etag, status, ids, code, entities, bulk
                case maximumReads = "max_subscriptions"
                case requests = "request_ids"
            }
        }
        let data = Data(text.utf8)
        guard let fields = try? Coding.decoder.decode(Fields.self, from: data) else { return nil }
        switch (fields.type, fields.id, fields.etag) {
        case ("ready", _, _):
            self = .ready(maximumReads: fields.maximumReads)
        case ("snapshot", let id?, let etag?), ("update", let id?, let etag?):
            guard let status = fields.status else { return nil }
            self = .answer(id: id, etag: etag, Reading(status: status, frame: data))
        case ("unchanged", let id?, let etag?):
            self = .unchanged(id: id, etag: etag)
        case ("refetch", _, _):
            self = .refetch(ids: fields.ids ?? [])
        case ("error", let id, _):
            self = .error(id: id, code: fields.code ?? "")
        case ("auth_required", _, _):
            self = .authRequired
        case ("changed", _, _):
            self = .changed(
                Changed(
                    rows: (fields.entities ?? []).map { ChangedRow(type: $0.type, id: $0.id) },
                    isBulk: fields.bulk ?? false,
                    isByAgent: fields.requests?.isEmpty == false))
        case ("snapshot", _, _), ("update", _, _), ("unchanged", _, _):
            return nil
        default:
            self = .unknown
        }
    }
}

/// One answer to a read, from the socket or over REST, not decoded yet.
struct Reading: Equatable, Sendable {
    let status: Int
    private let data: Data
    /// The answer is the `body` of a frame, not all of `data`.
    private let isFrame: Bool
    private let retryAfter: Int?

    init(status: Int, frame: Data) {
        self.status = status
        data = frame
        isFrame = true
        retryAfter = nil
    }

    init(_ answer: APIAnswer) {
        status = answer.status
        data = answer.body
        isFrame = false
        retryAfter = answer.retryAfter
    }

    var isRefusal: Bool { !(200..<300).contains(status) }

    /// Decodes the answer, away from the caller's actor: a page of the register takes a while.
    @concurrent func result<T: Decodable & Sendable>(as type: T.Type) async -> Result<
        T, PurserError
    > {
        do {
            if isRefusal {
                let body = isFrame ? try Coding.encoder.encode(decoded(JSONValue.self)) : data
                let answer = APIAnswer(status: status, body: body, retryAfter: retryAfter)
                return .failure(PurserError(answer) ?? .unreadable("a refusal"))
            }
            return .success(try decoded(type))
        } catch let error as DecodingError {
            return .failure(PurserError(unreadable: error))
        } catch {
            return .failure(.unreadable("unexpected \(Swift.type(of: error))"))
        }
    }

    private func decoded<T: Decodable>(_ type: T.Type) throws -> T {
        isFrame
            ? try Coding.decoder.decode(Frame<T>.self, from: data).body
            : try Coding.decoder.decode(type, from: data)
    }

    private struct Frame<T: Decodable>: Decodable {
        let body: T
    }
}

/// What the app does once the socket is closed.
enum AfterClose: Equatable, Sendable {
    /// The token expired or was revoked: ask the grant for another, once.
    case renewToken
    /// A newer socket of the same sign-in took this one's place. Two copies must not keep closing
    /// each other's.
    case waitLong
    /// The server refused a frame of ours. That is a mistake of this app, not the network.
    case waitAtLeast30Seconds
    case reconnect

    /// `code` nil: closed without one, or the connection was lost.
    init(code: Int?) {
        self =
            switch code {
            case 4401, 4403: .renewToken
            case 4429: .waitLong
            case 1008, 1009: .waitAtLeast30Seconds
            default: .reconnect
            }
    }
}

/// A delay that doubles.
struct Backoff: Sendable {
    private let first: Duration
    private let last: Duration
    private var upcoming: Duration

    init(from first: Duration, to last: Duration) {
        self.first = first
        self.last = last
        upcoming = first
    }

    static let reconnect = Backoff(from: .seconds(1), to: .seconds(30))
    static let evicted = Backoff(from: .seconds(30), to: .seconds(300))

    mutating func next() -> Duration {
        defer { upcoming = min(upcoming * 2, last) }
        return upcoming
    }

    mutating func reset() { upcoming = first }
}
