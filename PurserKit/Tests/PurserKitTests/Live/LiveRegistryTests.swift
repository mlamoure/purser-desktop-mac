import Foundation
import Testing

@testable import PurserKit

@Suite struct LiveRegistryTests {
    private func snapshot(_ id: String, _ etag: String, status: Int = 200) -> ServerFrame {
        .answer(id: id, etag: etag, Reading(status: status, frame: Data(etag.utf8)))
    }

    private func note(_ id: String, _ etag: String) -> LiveRegistry.Note {
        .answer(id: id, Reading(status: 200, frame: Data(etag.utf8)))
    }

    private func rest(_ body: String) -> APIAnswer { APIAnswer(status: 200, body: Data(body.utf8)) }

    private func etag(_ frame: String?) throws -> JSONValue? {
        let frame = try #require(frame)
        return try Coding.decoder.decode(JSONValue.self, from: Data(frame.utf8))["etag"]
    }

    @Test func aReadIsAskedAgainWithItsLastTag() throws {
        var registry = LiveRegistry()
        registry.subscribe("r1", .get("/transactions", query: [("limit", "200")]))
        #expect(try etag(registry.ask("r1")) == nil)
        #expect(registry.apply(snapshot("r1", "e1")) == note("r1", "e1"))
        #expect(registry.apply(snapshot("r1", "e2")) == note("r1", "e2"))
        #expect(try etag(registry.ask("r1")) == "e2")
        #expect(registry.apply(.unchanged(id: "r1", etag: "e2")) == .unchanged(id: "r1"))
        // Answers for a dropped read are stale.
        #expect(registry.unsubscribe("r1") != nil)
        #expect(registry.apply(snapshot("r1", "e3")) == nil)
        #expect(registry.ask("r1") == nil)
    }

    @Test func aHiddenPagesReadsWaitAndCatchUp() throws {
        var registry = LiveRegistry()
        registry.subscribe("overview", .get("/budgets"))
        registry.subscribe("register", .get("/transactions"))
        _ = registry.apply(snapshot("overview", "e1"))
        #expect(registry.pause("overview") == ClientFrame.unsubscribe(id: "overview").text)
        #expect(registry.pause("overview") == nil)
        #expect(registry.ask("overview") == nil)
        #expect(registry.toPoll(socketIsOpen: false) == ["register"])
        #expect(registry.empty == ["register"])
        registry.resume("overview")
        #expect(try etag(registry.ask("overview")) == "e1")
        // Dropped while hidden: the server already let go of it.
        _ = registry.pause("overview")
        #expect(registry.unsubscribe("overview") == nil)
    }

    @Test func refusedReadsMoveToREST() {
        var registry = LiveRegistry()
        registry.subscribe("big", .get("/transactions"))
        registry.subscribe("small", .get("/accounts"))
        #expect(
            registry.apply(.error(id: "big", code: "too_large")) == .movedToREST(id: "big"))
        #expect(registry.toPoll(socketIsOpen: true) == ["big"])
        #expect(registry.toPoll(socketIsOpen: false) == ["big", "small"])
        #expect(registry.ask("big") == nil)
        #expect(registry.polled("big", rest("1")) == .answer(id: "big", Reading(rest("1"))))
        #expect(registry.polled("big", rest("1")) == .unchanged(id: "big"))
        #expect(registry.polled("big", rest("2")) == .answer(id: "big", Reading(rest("2"))))
        // The server kept the read, and its answer fits again.
        #expect(registry.apply(snapshot("big", "e1")) == note("big", "e1"))
        #expect(registry.toPoll(socketIsOpen: true).isEmpty)
    }

    @Test func aReadTheServerCouldNotDoGoesBackToTheNextSocket() {
        var registry = LiveRegistry()
        registry.subscribe("one", .get("/accounts"))
        registry.subscribe("two", .get("/charts"))
        _ = registry.apply(.error(id: "one", code: "unavailable"))
        _ = registry.apply(.error(id: "two", code: "not_live"))
        #expect(registry.toPoll(socketIsOpen: true) == ["one", "two"])
        registry.reopened(maximumReads: nil)
        #expect(registry.toPoll(socketIsOpen: true) == ["two"])
    }

    /// Otherwise the server says "unchanged" about a copy that REST has replaced since.
    @Test func anAnswerOverRESTEndsTheSocketsTag() throws {
        var registry = LiveRegistry()
        registry.subscribe("r1", .get("/accounts"))
        _ = registry.apply(snapshot("r1", "e1"))
        _ = registry.polled("r1", rest("changed while the socket was down"))
        #expect(try etag(registry.ask("r1")) == nil)
    }

    @Test func aRefusedTokenIsNotTheReadsAnswer() {
        var registry = LiveRegistry()
        registry.subscribe("r1", .get("/accounts"))
        #expect(registry.apply(snapshot("r1", "e", status: 401)) == nil)
        #expect(registry.apply(snapshot("r1", "e1")) == note("r1", "e1"))
        #expect(registry.apply(snapshot("r1", "e", status: 401)) == nil)
        #expect(registry.apply(snapshot("r1", "e", status: 401)) == .movedToREST(id: "r1"))
    }

    @Test func theServersLimitsHold() {
        var registry = LiveRegistry()
        registry.reopened(maximumReads: 2)
        for id in ["a", "b", "c"] { registry.subscribe(id, .get("/\(id)")) }
        #expect(registry.ask("b") != nil)
        #expect(registry.reads["c"]?.via == .rest("too_many"))
        registry = LiveRegistry()
        let long = String(repeating: "x", count: LiveProtocol.maximumFrame)
        registry.subscribe("q", .get("/transactions", query: [("q", long)]))
        #expect(registry.ask("q") == nil)
        #expect(registry.reads["q"]?.via == .rest("too_large"))
        // A read that is a POST cannot be subscribed to.
        registry.subscribe("preview", .json("POST", "/rules/preview", [:]))
        #expect(registry.reads["preview"]?.via == .rest("not_live"))
    }
}
