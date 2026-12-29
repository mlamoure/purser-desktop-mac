import Foundation
import Testing

@testable import PurserKit

/// What the test reads are about.
struct Named: Decodable, Equatable, Sendable {
    let n: String
}

/// `Reads` with a sign-in, a socket, a REST server and a clock that the test plays.
@MainActor final class LiveBench {
    let clock = TestClock()
    let link = FakeLink()
    let backend = FakeBackend()
    /// Says that the Mac woke up.
    let wake: AsyncStream<Void>.Continuation
    private(set) var reads: Reads?

    init(hasSocket: Bool = true) {
        let (stream, wake) = AsyncStream<Void>.makeStream()
        self.wake = wake
        let socket = LiveSocket(link: link) { stream }
        reads = Reads(backend: backend, socket: hasSocket ? socket : nil, clock: clock)
    }

    func releaseReads() { reads = nil }

    var status: LiveStatus? { reads?.status }

    /// What one watch was handed: the value's name, or the error.
    final class Page {
        var got: [String] = []
        var errors: [PurserError] = []
        var watch: Watch?
    }

    func page(_ path: String, query: [(String, String)] = []) -> Page {
        let page = Page()
        page.watch = reads?.watch(.get(path, query: query), as: Named.self) { [weak page] result in
            switch result {
            case .success(let value): page?.got.append(value.n)
            case .failure(let error): page?.errors.append(error)
            }
        }
        return page
    }

    /// Waits for socket number `count` and its first frame, and lets it sign in.
    @discardableResult func open(
        _ count: Int = 1, _ location: SourceLocation = #_sourceLocation
    ) async throws -> FakeChannel {
        await eventually("socket \(count) signs in", location) {
            link.channels.count >= count && !link.channels[count - 1].sent.isEmpty
        }
        let channel = try #require(link.channels.dropFirst(count - 1).first)
        #expect(channel.sent.first?["type"] == "auth", sourceLocation: location)
        channel.answer(#"{"type":"ready","protocol":1,"max_subscriptions":200,"expires_at":null}"#)
        await eventually("open", location) { status == .on }
        return channel
    }

    /// The server closes a socket, or it is lost. Waits until the app is done with it, so that the
    /// waits on the clock are those after the loss.
    func drop(
        _ channel: FakeChannel?, _ code: Int? = nil,
        _ location: SourceLocation = #_sourceLocation
    ) async {
        channel?.end(code)
        await eventually("the socket is given up", location) { channel?.isClosedByApp == true }
    }

    /// Waits until the socket was asked for a path, and returns the last `subscribe` for it.
    func asked(
        _ channel: FakeChannel, _ path: String, times: Int = 1,
        _ location: SourceLocation = #_sourceLocation
    ) async throws -> JSONValue {
        let frames = { channel.sent("subscribe").filter { $0["path"] == .string(path) } }
        await eventually("asks for \(path)", location) { frames().count >= times }
        #expect(frames().count == times, sourceLocation: location)
        return try #require(frames().last, sourceLocation: location)
    }
}

extension JSONValue {
    var word: String { if case .string(let word) = self { word } else { "" } }
}

/// A `snapshot` or an `update` for the read of a `subscribe` frame.
func answer(_ frame: JSONValue, _ n: String, etag: String, kind: String = "snapshot") -> String {
    """
    {"type":"\(kind)","id":"\(frame["id"]!.word)","etag":"\(etag)","status":200,\
    "body":{"n":"\(n)"}}
    """
}
