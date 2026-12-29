import Foundation
import Testing

@testable import PurserKit

/// The page's suites, one test at a time: many models at once leave the main actor no time for tests
/// that measure theirs.
@Suite(.serialized) enum AttentionSuites {}

/// The page's model on the synthetic server, with everything read.
@MainActor final class AttentionBench {
    let backend = SyntheticBackend(rows: 60)
    let server: SyntheticAttention
    let reads: Reads
    let model: AttentionModel

    init(
        _ mode: SyntheticAttention.Mode? = nil, limit: Int? = nil, waits: Bool = true,
        _ location: SourceLocation = #_sourceLocation,
        change: (SyntheticBackend) -> Void = { _ in },
        through: (SyntheticBackend) -> any PurserBackend = { $0 }
    ) async {
        server = backend.answerAttention(mode)
        change(backend)
        reads = Reads(backend: through(backend), socket: nil)
        let values = Values(
            locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "America/New_York")!
        )
        model = AttentionModel(
            client: PurserClient(backend), reads: reads, limit: limit, values: { values },
            today: { LedgerDay("2026-12-26") })
        if waits { await settled(location) }
    }

    /// Nothing is on its way.
    func settled(_ location: SourceLocation = #_sourceLocation) async {
        await eventually("everything is read", location) {
            !model.isChecking && !model.groups.contains { $0.isReading }
                && !model.items.contains { item in
                    item.isBusy || item.lines.contains { $0.text.hasSuffix("matches…") }
                } && !model.names.name("assets.savings").isEmpty && !model.accounts.isEmpty
        }
    }

    func group(_ type: String) throws -> AttentionSection {
        try #require(model.groups.first { $0.id == type }, "no group \(type)")
    }

    func item(_ title: String, in type: String? = nil) throws -> AttentionItem {
        try #require(
            model.items.first { $0.title == title && (type == nil || $0.type == type) },
            "no item \(title)")
    }

    func only(_ type: String) throws -> AttentionItem { try #require(try group(type).items.first) }

    func press(_ title: String, on item: AttentionItem) async throws {
        let now = try #require(model.item(item.id), "\(item.title) is gone")
        let button = try #require(
            now.actions.first { $0.title.hasPrefix(title) },
            "no \(title) among \(now.actions.map(\.title))")
        try await model.perform(button.action, on: item.id)
    }

    /// The last write, as method and path, and what it carried.
    var last: (call: String, body: JSONValue)? {
        server.writes.last.map { ("\($0.method) \($0.path)", $0.json) }
    }

    func now(_ item: AttentionItem) throws -> AttentionItem { try #require(model.item(item.id)) }
}

/// Holds back the answers of a list's second page until the gate opens.
struct SecondPageLater: PurserBackend {
    let backend: SyntheticBackend
    let gate: TestPurser.Gate

    func send(_ request: APIRequest) async throws -> APIAnswer {
        if request.query.contains(where: { $0.name == "offset" && $0.value == "25" }) {
            await gate.wait()
        }
        return try await backend.send(request)
    }
}

extension AttentionItem {
    var texts: [String] { lines.map(\.text) }
    var buttonTitles: [String] { buttons.map(\.title) }
    var menuTitles: [String] { menu.map(\.title) }
    /// The id the server knows its row or card by.
    var server: String { links.first ?? "" }
}
