import Foundation
import Synchronization
import Testing

@testable import PurserKit

@MainActor @Suite struct ReadsTests {
    private let bench = LiveBench()

    private func aMoment() async { try? await Task.sleep(for: .milliseconds(60)) }

    /// A page that shows "one", and the socket it came from.
    private func shown(
        _ path: String = "/accounts", _ location: SourceLocation = #_sourceLocation
    ) async throws -> (LiveBench.Page, FakeChannel, JSONValue) {
        let page = bench.page(path)
        let channel = try await bench.open(1, location)
        let frame = try await bench.asked(channel, path, times: 1, location)
        channel.answer(answer(frame, "one", etag: "e1"))
        await eventually("the first answer", location) { page.got == ["one"] }
        return (page, channel, frame)
    }

    @Test func equalRequestsShareOneRead() async throws {
        let first = bench.page("/transactions", query: [("account", "a"), ("limit", "50")])
        let second = bench.page("/transactions", query: [("limit", "50"), ("account", "a")])
        let other = bench.page("/transactions", query: [("account", "b"), ("limit", "50")])
        let channel = try await bench.open()
        let last = try await bench.asked(channel, "/transactions", times: 2)
        let frame = try #require(channel.sent("subscribe").first { $0 != last })
        channel.answer(answer(frame, "one", etag: "e1"))
        await eventually("both get it") { first.got == ["one"] && second.got == ["one"] }
        #expect(other.got.isEmpty)
        // A window that opens later gets what is already here.
        let late = bench.page("/transactions", query: [("account", "a"), ("limit", "50")])
        await eventually("the late one gets it") { late.got == ["one"] }
        #expect(channel.sent("subscribe").count == 2)
        // The read ends with its last watch, released or cancelled.
        first.watch = nil
        second.watch?.cancel()
        await aMoment()
        #expect(channel.sent("unsubscribe").isEmpty)
        late.watch = nil
        await eventually("lets go") { channel.sent("unsubscribe").count == 1 }
        #expect(channel.sent("unsubscribe").first?["id"] == frame["id"])
        channel.answer(answer(frame, "two", etag: "e2", kind: "update"))
        await aMoment()
        #expect(first.got == ["one"] && second.got == ["one"] && late.got == ["one"])
    }

    @Test func aPausedWatchCatchesUp() async throws {
        let (page, channel, frame) = try await shown()
        page.watch?.pause()
        await eventually("stops reading") { channel.sent("unsubscribe").count == 1 }
        channel.answer(answer(frame, "unseen", etag: "e2", kind: "update"))
        await aMoment()
        #expect(page.got == ["one"])
        page.watch?.resume()
        #expect(try await bench.asked(channel, "/accounts", times: 2)["etag"] == "e2")
        await eventually("gets what it missed") { page.got == ["one", "unseen"] }
    }

    @Test func aReadGoesOnWhileOneOfItsPagesIsInSight() async throws {
        let (page, channel, frame) = try await shown()
        let other = bench.page("/accounts")
        await eventually("the other page") { other.got == ["one"] }
        page.watch?.pause()
        channel.answer(answer(frame, "two", etag: "e2", kind: "update"))
        channel.answer(answer(frame, "three", etag: "e3", kind: "update"))
        await eventually("the page in sight") { other.got.last == "three" }
        #expect(page.got == ["one"] && channel.sent("unsubscribe").isEmpty)
        // Only the newest: what came between is over.
        page.watch?.resume()
        await eventually("catches up") { page.got == ["one", "three"] }
        #expect(channel.sent("subscribe").count == 1)
    }

    @Test func refreshAsksAgainWhateverTheQuery() async throws {
        let one = bench.page("/transactions", query: [("account", "a")])
        let two = bench.page("/transactions", query: [("account", "b")])
        let other = bench.page("/accounts")
        let channel = try await bench.open()
        _ = try await bench.asked(channel, "/transactions", times: 2)
        _ = try await bench.asked(channel, "/accounts")
        bench.reads?.refresh("/transactions", "/nobody-reads-this")
        _ = try await bench.asked(channel, "/transactions", times: 4)
        #expect(channel.sent("subscribe").count == 5)
        withExtendedLifetime((one, two, other)) {}
    }

    @Test func aFailureKeepsTheLastValueAndIsSaidOnce() async {
        let bench = LiveBench(hasSocket: false)
        let page = bench.page("/accounts")
        await eventually("the first answer") { page.got == ["rest"] }
        let down = PurserError.unreachable("down")
        bench.backend.answer { _ in throw down }
        for reads in 2...3 {
            await bench.clock.pass(.seconds(30))
            await eventually("reads") { bench.backend.requests.count == reads }
        }
        await eventually("the failure") { page.errors == [down] }
        await aMoment()
        #expect(page.errors == [down])
        // A window that opens now gets both.
        let late = bench.page("/accounts")
        await eventually("the late one") { late.got == ["rest"] && late.errors == [down] }
        // The same answer as before: the pages must hear that the failure is over.
        bench.backend.answer(#"{"n":"rest"}"#)
        await bench.clock.pass(.seconds(30))
        await eventually("is back") { page.got == ["rest", "rest"] }
        // And then no more, while nothing changes.
        await bench.clock.pass(.seconds(30))
        await eventually("reads") { bench.backend.requests.count == 5 }
        await aMoment()
        #expect(page.got == ["rest", "rest"] && page.errors == [down])
    }

    @Test func aRefusalIsReported() async throws {
        let (page, channel, frame) = try await shown()
        channel.answer(
            """
            {"type":"update","id":"\(frame["id"]!.word)","etag":"e2","status":404,\
            "body":{"detail":"Account not found"}}
            """)
        let refusal = PurserError.refused(
            status: 404, code: nil, message: "Account not found", retryAfter: nil)
        await eventually("the refusal") { page.errors == [refusal] }
        #expect(page.got == ["one"])
    }

    @Test func withoutASocketEveryReadIsPolled() async {
        let bench = LiveBench(hasSocket: false)
        #expect(bench.status == .off)
        let page = bench.page("/accounts")
        await eventually("the first answer") { page.got == ["rest"] }
        bench.backend.answer(#"{"n":"two"}"#)
        bench.reads?.refresh("/accounts")
        await eventually("after a write") { page.got == ["rest", "two"] }
        page.watch?.pause()
        // Orders are carried out one after the other, so once a later one is, it is paused.
        let later = bench.page("/payees")
        await eventually("the later order is carried out") { later.got == ["two"] }
        await bench.clock.pass(.seconds(30))
        await aMoment()
        #expect(bench.backend.reads("/accounts") == 2)
        bench.backend.answer(#"{"n":"three"}"#)
        page.watch?.resume()
        await eventually("catches up") { page.got.last == "three" }
        #expect(bench.link.channels.isEmpty)
    }

    /// The answer to the read before a write must not be the last word.
    @Test func refreshDuringAReadReadsOnceMore() async {
        let bench = LiveBench(hasSocket: false)
        let serial = Mutex(0)
        let isHeld = Mutex(true)
        bench.backend.answer { request in
            guard request.path == "/accounts" else {
                return APIAnswer(status: 200, body: Data(#"{"n":"other"}"#.utf8))
            }
            let n = serial.withLock { serial in
                serial += 1
                return serial
            }
            while isHeld.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(2)) }
            return APIAnswer(status: 200, body: Data(#"{"n":"\#(n)"}"#.utf8))
        }
        let page = bench.page("/accounts")
        await eventually("reads") { serial.withLock { $0 } == 1 }
        for _ in 0..<5 { bench.reads?.refresh("/accounts") }
        // Orders are carried out one after the other, so once a later one is, the five were. Only
        // then does the first read end, however busy the Mac is.
        let later = bench.page("/payees")
        await eventually("the later order is carried out") { later.got == ["other"] }
        isHeld.withLock { $0 = false }
        await eventually("reads once more") { page.got == ["1", "2"] }
        try? await Task.sleep(for: .milliseconds(150))
        #expect(serial.withLock { $0 } == 2)
    }

    @Test func noticesNameTheAgent() async throws {
        var heard: [ChangeNotice] = []
        let watch = bench.reads?.onChange { heard.append($0) }
        let channel = try await bench.open()
        let frame = try await bench.asked(channel, "/agent-requests/summary")
        let byAgent = """
            {"type":"changed","request_ids":["q1"],\
            "entities":[{"type":"transaction","id":"t1"}]}
            """
        let row = ChangedRow(type: "transaction", id: "t1")
        channel.answer(byAgent)
        await eventually("before the name is known") { heard.count == 1 }
        #expect(heard == [ChangeNotice(rows: [row], agentName: "Agent")])
        channel.answer(
            """
            {"type":"snapshot","id":"\(frame["id"]!.word)","etag":"e1","status":200,\
            "body":{"queued":0,"claimed":1,"answered_unseen":0,"agent":{"name":"Robin"}}}
            """)
        await eventually("the name") { bench.reads?.agentName == "Robin" }
        channel.answer(byAgent)
        channel.answer(#"{"type":"changed","entities":[{"type":"transaction","id":"t1"}]}"#)
        channel.answer(#"{"type":"changed","bulk":true}"#)
        await eventually("the notices") { heard.count == 4 }
        #expect(
            heard.dropFirst() == [
                ChangeNotice(rows: [row], agentName: "Robin"), ChangeNotice(rows: [row]),
                ChangeNotice(rows: [], isBulk: true),
            ])
        watch?.cancel()
        channel.answer(byAgent)
        await aMoment()
        #expect(heard.count == 4)
    }

    @Test func answersAreDecodedAwayFromTheMainThread() async {
        struct Where: Decodable, Sendable {
            let wasMain: Bool
            init(from decoder: any Decoder) throws { wasMain = Thread.isMainThread }
        }
        let bench = LiveBench(hasSocket: false)
        var wasMain: Bool?
        let watch = bench.reads?.watch(.get("/accounts"), as: Where.self) { result in
            MainActor.assertIsolated()
            wasMain = try? result.get().wasMain
        }
        await eventually("the answer") { wasMain != nil }
        #expect(wasMain == false)
        watch?.cancel()
    }

    @Test func stoppingClosesTheSocketForGood() async throws {
        let (page, channel, frame) = try await shown()
        bench.reads?.stop()
        #expect(bench.status == .off)
        await eventually("closes") { channel.isClosedByApp }
        channel.answer(answer(frame, "two", etag: "e2", kind: "update"))
        await aMoment()
        #expect(page.got == ["one"] && bench.link.channels.count == 1)
        #expect(bench.status == .off && bench.clock.waits.isEmpty)
    }

    @Test func whatWasOnItsWayWhenItStoppedChangesNothing() async throws {
        let (page, _, _) = try await shown()
        let reads = try #require(bench.reads)
        reads.stop()
        reads.take(.status(.on))
        #expect(reads.status == .off && page.got == ["one"])
    }

    @Test func releasingItClosesTheSocket() async throws {
        let (page, channel, _) = try await shown()
        bench.releaseReads()
        await eventually("closes") { channel.isClosedByApp }
        page.watch?.pause()
        page.watch = nil
    }
}
