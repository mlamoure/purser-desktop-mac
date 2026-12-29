import Foundation
import Testing

@testable import PurserKit

/// When the app connects, signs in, waits and reads over REST. The clock is the test's.
@MainActor @Suite struct LiveDriverTests {
    private let bench = LiveBench()
    private var clock: TestClock { bench.clock }
    private var link: FakeLink { bench.link }
    private var backend: FakeBackend { bench.backend }

    /// Long enough for something wrong to show.
    private func aMoment() async { try? await Task.sleep(for: .milliseconds(60)) }

    private func opens(_ count: Int, _ location: SourceLocation = #_sourceLocation) async {
        await eventually("opens socket \(count)", location) { link.channels.count == count }
    }

    // MARK: Opening and closing

    @Test func theTokenIsTheFirstFrameAndReadsFollowReady() async throws {
        let page = bench.page("/accounts", query: [("include_hidden", "true")])
        await opens(1)
        let channel = link.channels[0]
        await eventually("signs in") { !channel.sent.isEmpty }
        await aMoment()
        #expect(channel.sent == [["type": "auth", "token": "token-1"]])
        #expect(bench.status == .connecting)
        try await bench.open()
        let frame = try await bench.asked(channel, "/accounts")
        #expect(frame["query"] == ["include_hidden": "true"] && frame["etag"] == nil)
        channel.answer(answer(frame, "one", etag: "e1"))
        await eventually("the snapshot") { page.got == ["one"] }
        channel.answer(answer(frame, "two", etag: "e2", kind: "update"))
        await eventually("the update") { page.got == ["one", "two"] }
        #expect(backend.requests.isEmpty)
    }

    @Test func aLostSocketIsRetriedWithTheLastTag() async throws {
        let page = bench.page("/accounts")
        var channel = try await bench.open()
        channel.answer(answer(try await bench.asked(channel, "/accounts"), "one", etag: "e1"))
        await eventually("the snapshot") { page.got == ["one"] }
        await bench.drop(channel, 1012)
        await eventually("says so") { bench.status == .reconnecting }
        for (count, delay) in zip(2..., [1, 2, 4]) {
            // The reads with nothing to show wait 2 seconds as well.
            await clock.pass(.seconds(delay), waits: delay == 2 ? 2 : 1)
            await opens(count)
            await bench.drop(link.channels.last)
        }
        await clock.pass(.seconds(8))
        channel = try await bench.open(5)
        let frame = try await bench.asked(channel, "/accounts")
        #expect(frame["etag"] == "e1")
        channel.answer(#"{"type":"unchanged","id":"\#(frame["id"]!.word)","etag":"e1"}"#)
        // Once open, the next loss starts at a second again.
        await bench.drop(channel)
        await clock.pass(.seconds(1))
        await opens(6)
        #expect(page.got == ["one"] && page.errors.isEmpty)
    }

    @Test func aSocketThatIsNotLetInIsGivenUpAfter20Seconds() async {
        await opens(1)
        await clock.pass(.seconds(20))
        await clock.pass(.seconds(1))
        await opens(2)
        #expect(link.channels[0].isClosedByApp)
    }

    @Test func aReplacedSocketWaitsLongAndPollsMeanwhile() async throws {
        let page = bench.page("/accounts")
        for (count, delay) in [(1, 30), (2, 60), (3, 120)] {
            let channel = try await bench.open(count)
            await bench.drop(channel, 4429)
            await eventually("says so") { bench.status == .unavailable }
            await eventually("reads over REST") { page.got == ["rest"] }
            // The next round over REST is in 30 seconds as well.
            await clock.pass(.seconds(delay), waits: delay == 30 ? 2 : 1)
        }
    }

    @Test(arguments: [1008, 1009]) func aRefusedFrameIsNotRepeatedSoon(code: Int) async throws {
        await bench.drop(try await bench.open(), code)
        await eventually("waits") { clock.waits.contains(.seconds(30)) }
        clock.advance(by: .seconds(29))
        await aMoment()
        #expect(link.channels.count == 1)
        clock.advance(by: .seconds(1))
        await opens(2)
    }

    @Test func theMacWakingUpConnectsAtOnce() async throws {
        try await bench.open()
        bench.wake.yield()
        let second = try await bench.open(2)
        #expect(link.channels[0].isClosedByApp)
        // Also out of a long wait, which then starts over.
        await bench.drop(second, 4429)
        await eventually("waits") { bench.status == .unavailable }
        bench.wake.yield()
        try await bench.open(3)
        #expect(clock.now.offset == .zero)
    }

    // MARK: The token

    @Test func aNewTokenGoesOutOnTheSameSocket() async throws {
        let channel = try await bench.open()
        link.renew()
        await aMoment()
        #expect(channel.sent("auth").count == 1, "the server ignores one within 2 seconds")
        await clock.pass(.seconds(2))
        await eventually("sends it") {
            channel.sent("auth").map { $0["token"]!.word } == ["token-1", "token-2"]
        }
        #expect(link.channels.count == 1 && link.renewals.isEmpty)
    }

    @Test func theServerAskingForATokenGetsANewOne() async throws {
        let channel = try await bench.open()
        await clock.pass(.seconds(2))
        await aMoment()
        channel.answer(#"{"type":"auth_required"}"#)
        await eventually("answers") { channel.sent("auth").last?["token"] == "token-2" }
        #expect(link.renewals == [1])
        // Asked before the server read that answer: another refresh would go round for ever.
        channel.answer(#"{"type":"auth_required"}"#)
        channel.answer(#"{"type":"ready","expires_at":null}"#)
        await aMoment()
        #expect(link.renewals == [1] && channel.sent("auth").count == 2)
    }

    @Test func aTokenThatCameTooSoonIsSentAgain() async throws {
        let channel = try await bench.open()
        await clock.pass(.seconds(2))
        await aMoment()
        link.renew()
        await eventually("sends it") { channel.sent("auth").count == 2 }
        // Frames are taken in order, so once the notice is heard, the refusal was taken.
        var isTaken = false
        let watch = bench.reads?.onChange { _ in isTaken = true }
        channel.answer(#"{"type":"error","code":"auth_too_soon","detail":"wait"}"#)
        channel.answer(#"{"type":"changed","entities":[]}"#)
        await eventually("takes the refusal") { isTaken }
        await clock.pass(.seconds(2))
        await eventually("sends it again") {
            channel.sent("auth").map { $0["token"]!.word } == ["token-1", "token-2", "token-2"]
        }
        watch?.cancel()
    }

    @Test func aRefusedTokenIsReplacedOnce() async throws {
        await bench.drop(try await bench.open(), 4401)
        await clock.pass(.seconds(1))
        let channel = try await bench.open(2)
        #expect(channel.sent("auth").map { $0["token"]!.word } == ["token-2"])
        #expect(link.renewals == [1])
    }

    @Test func aRefusedRefreshEndsIt() async throws {
        let page = bench.page("/accounts")
        let channel = try await bench.open()
        link.endSignIn()
        await bench.drop(channel, 4401)
        await eventually("is off") { bench.status == .off }
        #expect(link.renewals == [1] && link.channels.count == 1)
        #expect(page.errors.isEmpty)
    }

    // MARK: REST in place of the socket

    @Test func aRefusedUpgradePollsEveryRead() async throws {
        link.refuse(with: 400)
        let page = bench.page("/accounts")
        await eventually("says so") { bench.status == .unavailable }
        await eventually("reads over REST") { page.got == ["rest"] }
        await clock.pass(.seconds(1))
        await opens(2)
        #expect(backend.requests.count == 1, "the second refusal does not read again")
        // A page that opens meanwhile does not wait for the next round.
        let other = bench.page("/budgets")
        await eventually("reads the new page") { other.got == ["rest"] }
        backend.answer(#"{"n":"later"}"#)
        await clock.pass(.seconds(30))
        await eventually("reads again") { page.got == ["rest", "later"] }
        link.refuse(with: nil)
        await eventually("tries again") { clock.waits.contains { $0 <= .seconds(4) } }
        clock.advance(by: .seconds(4))
        await eventually("connects") { link.channels.last?.status == 101 }
        try await bench.open(link.channels.count)
    }

    @Test func aSocketThatStaysAwayIsReplacedByREST() async throws {
        let shown = bench.page("/accounts")
        let channel = try await bench.open()
        channel.answer(answer(try await bench.asked(channel, "/accounts"), "one", etag: "e1"))
        await eventually("the snapshot") { shown.got == ["one"] }
        // It connects again, but the server never says "ready".
        await bench.drop(channel)
        let empty = bench.page("/budgets")
        // The two seconds until REST count from the loss, as the second until the next socket does.
        await eventually("waits for both") { clock.waits == [.seconds(1), .seconds(2)] }
        await clock.pass(.seconds(1))
        await opens(2)
        await aMoment()
        #expect(backend.requests.isEmpty)
        clock.advance(by: .seconds(1))
        // A page with nothing to show waits 2 seconds, the others 30.
        await eventually("reads what is empty") { empty.got == ["rest"] }
        await aMoment()
        #expect(backend.requests.map(\.path) == ["/budgets"])
        await clock.pass(.seconds(28))
        await eventually("reads everything") { shown.got == ["one", "rest"] }
        #expect(bench.status == .reconnecting)
    }

    @Test func aReadTheSocketRefusesIsPolled() async throws {
        let big = bench.page("/transactions")
        let small = bench.page("/accounts")
        let channel = try await bench.open()
        channel.answer(answer(try await bench.asked(channel, "/accounts"), "one", etag: "e1"))
        let id = try await bench.asked(channel, "/transactions")["id"]!.word
        channel.answer(#"{"type":"error","id":"\#(id)","code":"too_large","detail":"REST"}"#)
        await eventually("reads it over REST") { big.got == ["rest"] }
        backend.answer(#"{"n":"later"}"#)
        await clock.pass(.seconds(30))
        await eventually("reads it again") { big.got == ["rest", "later"] }
        // A write is not left waiting for the next round.
        backend.answer(#"{"n":"written"}"#)
        channel.answer(#"{"type":"changed","entities":[]}"#)
        await clock.pass(.milliseconds(250))
        await eventually("reads it after a write") { big.got.last == "written" }
        #expect(small.got == ["one"] && backend.reads("/accounts") == 0)
        #expect(bench.status == .on)
    }

    @Test func aReadTheSocketDoesNotAnswerIsReadOverREST() async throws {
        let page = bench.page("/slow")
        let channel = try await bench.open()
        let frame = try await bench.asked(channel, "/slow")
        await clock.pass(.seconds(15))
        await eventually("reads it over REST") { page.got == ["rest"] }
        channel.answer(answer(frame, "live", etag: "e1"))
        await eventually("the socket goes on") { page.got == ["rest", "live"] }
    }

    @Test func anOlderAnswerOverRESTIsDropped() async throws {
        let page = bench.page("/slow")
        let channel = try await bench.open()
        let frame = try await bench.asked(channel, "/slow")
        let gate = TestPurser.Gate()
        backend.answer { _ in
            await gate.wait()
            return APIAnswer(status: 200, body: Data(#"{"n":"old"}"#.utf8))
        }
        await clock.pass(.seconds(15))
        await eventually("asks REST") { backend.requests.count == 1 }
        channel.answer(answer(frame, "new", etag: "e1"))
        await eventually("the socket's answer") { page.got == ["new"] }
        gate.open()
        await aMoment()
        #expect(page.got == ["new"] && page.errors.isEmpty)
    }

    @Test func aServerThatIsBehindIsAskedAgain() async throws {
        _ = bench.page("/gone")
        let page = bench.page("/accounts")
        let channel = try await bench.open()
        let frame = try await bench.asked(channel, "/accounts")
        channel.answer(answer(frame, "one", etag: "e1"))
        await eventually("the snapshot") { page.got == ["one"] }
        channel.answer(#"{"type":"refetch","ids":["\#(frame["id"]!.word)","unknown"]}"#)
        #expect(try await bench.asked(channel, "/accounts", times: 2)["etag"] == "e1")
    }
}
