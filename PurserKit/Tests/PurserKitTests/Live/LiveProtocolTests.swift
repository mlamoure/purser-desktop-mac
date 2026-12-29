import Foundation
import Testing

@testable import PurserKit

@Suite struct LiveProtocolTests {
    private func json(_ text: String) throws -> JSONValue {
        try Coding.decoder.decode(JSONValue.self, from: Data(text.utf8))
    }

    @Test func framesOfTheApp() throws {
        #expect(
            try json(ClientFrame.auth(token: "tok").text) == ["type": "auth", "token": "tok"])
        let request = APIRequest.get(
            "/transactions",
            query: [("account", "a1"), ("status", "pending"), ("status", "posted")]
        )
        #expect(
            try json(ClientFrame.subscribe(id: "r1", request, etag: nil).text) == [
                "type": "subscribe", "id": "r1", "path": "/transactions",
                "query": ["account": "a1", "status": ["pending", "posted"]],
            ])
        // The server refuses a frame with any other member.
        #expect(
            try json(ClientFrame.subscribe(id: "r1", .get("/x"), etag: "e1").text) == [
                "type": "subscribe", "id": "r1", "path": "/x", "query": [:], "etag": "e1",
            ])
        #expect(
            try json(ClientFrame.unsubscribe(id: "r1").text) == ["type": "unsubscribe", "id": "r1"])
    }

    @Test func framesOfTheServer() throws {
        #expect(
            ServerFrame(
                #"{"type":"ready","protocol":1,"max_subscriptions":200,"expires_at":"2026-12-20"}"#)
                == .ready(maximumReads: 200))
        #expect(
            ServerFrame(#"{"type":"ready","expires_at":null}"#) == .ready(maximumReads: nil))
        #expect(
            ServerFrame(#"{"type":"unchanged","id":"r","etag":"e"}"#)
                == .unchanged(id: "r", etag: "e"))
        #expect(
            ServerFrame(#"{"type":"refetch","ids":["a","b"]}"#) == .refetch(ids: ["a", "b"]))
        #expect(
            ServerFrame(#"{"type":"error","id":"r","code":"too_large","detail":"over REST"}"#)
                == .error(id: "r", code: "too_large"))
        #expect(
            ServerFrame(#"{"type":"error","code":"auth_too_soon","detail":"wait"}"#)
                == .error(id: nil, code: "auth_too_soon"))
        #expect(ServerFrame(#"{"type":"auth_required"}"#) == .authRequired)
        #expect(
            ServerFrame(
                """
                {"type":"changed","token_id":"t","request_ids":["q1"],"entities":\
                [{"type":"transaction","id":"t1"},{"type":"account","id":"a1"}]}
                """)
                == .changed(
                    .init(
                        rows: [
                            .init(type: "transaction", id: "t1"), .init(type: "account", id: "a1"),
                        ],
                        isByAgent: true)))
        #expect(ServerFrame(#"{"type":"changed","bulk":true}"#) == .changed(.init(isBulk: true)))
        #expect(ServerFrame(#"{"type":"something_new","x":1}"#) == .unknown)
        #expect(ServerFrame("not json") == nil)
        #expect(ServerFrame(#"{"type":"update","id":"r"}"#) == nil)
    }

    @Test func anAnswerIsItsBody() async throws {
        let frame = ServerFrame(
            #"{"type":"update","id":"r-1","etag":"e2","status":200,"body":{"n":"new"}}"#)
        guard case .answer("r-1", "e2", let reading) = frame else {
            Issue.record("\(String(describing: frame))")
            return
        }
        #expect(await reading.result(as: Named.self) == .success(Named(n: "new")))
        #expect(
            await reading.result(as: [String].self)
                == .failure(
                    .unreadable("answer.body: not Array<Any>")
                ))
    }

    /// A refusal reads the same whichever way it came.
    @Test func aRefusalKeepsItsCode() async throws {
        let body = #"{"detail":{"code":"browser_sign_in_required","message":"Sign in."}}"#
        let expected = PurserError.refused(
            status: 403, code: "browser_sign_in_required", message: "Sign in.", retryAfter: nil)
        guard
            case .answer(_, _, let live) = ServerFrame(
                #"{"type":"snapshot","id":"r","etag":"e","status":403,"body":\#(body)}"#)
        else {
            Issue.record("not an answer")
            return
        }
        #expect(await live.result(as: Named.self) == .failure(expected))
        let rest = Reading(APIAnswer(status: 403, body: Data(body.utf8)))
        #expect(await rest.result(as: Named.self) == .failure(expected))
    }

    @Test func closeCodesDecideWhatHappensNext() {
        #expect(AfterClose(code: 4401) == .renewToken)
        #expect(AfterClose(code: 4429) == .waitLong)
        #expect(AfterClose(code: 1008) == .waitAtLeast30Seconds)
        #expect(AfterClose(code: 1009) == .waitAtLeast30Seconds)
        for code in [1000, 1001, 1006, 1011, 1012, 1013, nil] {
            #expect(AfterClose(code: code) == .reconnect)
        }
    }

    @Test func delaysDoubleToTheirCap() {
        var reconnect = Backoff.reconnect
        #expect(
            (0..<7).map { _ in reconnect.next() } == [1, 2, 4, 8, 16, 30, 30].map { .seconds($0) })
        reconnect.reset()
        #expect(reconnect.next() == .seconds(1))
        var evicted = Backoff.evicted
        #expect(
            (0..<5).map { _ in evicted.next() } == [30, 60, 120, 240, 300].map { .seconds($0) })
    }

    @Test func theStatusInWords() {
        #expect(LiveStatus.off.words == "Live updates: off")
        #expect(LiveStatus.connecting.words == "Live updates: connecting")
        #expect(LiveStatus.on.words == "Live updates: on")
        #expect(LiveStatus.reconnecting.words == "Live updates: reconnecting")
        #expect(
            LiveStatus.unavailable.words == "Live updates unavailable, refreshing every 30 seconds")
    }
}
