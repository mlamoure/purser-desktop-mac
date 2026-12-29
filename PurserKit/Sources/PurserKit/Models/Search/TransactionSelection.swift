import Foundation

/// Transactions a link names, in its order: the server's `/selection?id=…&note=…`, which an agent
/// answers with in place of the figures themselves.
public struct TransactionSelection: Hashable, Sendable, Codable {
    public var ids: [String]
    /// What the link says of the rows. It may name a payee, so it is not written to disk.
    public var note: String? = nil

    private enum CodingKeys: CodingKey { case ids }

    public init(ids: [String], note: String? = nil) {
        var seen = Set<String>()
        self.ids = ids.filter { !$0.isEmpty && seen.insert($0).inserted }
        self.note = note?.nonblank
    }

    /// Reads the names and values of a link's query.
    public init(link: [(String, String)]) {
        self.init(
            ids: link.filter { $0.0 == "id" }.map(\.1), note: link.first { $0.0 == "note" }?.1)
    }

    public var link: [(String, String)] {
        ids.map { ("id", $0) } + (note.map { [("note", $0)] } ?? [])
    }

    /// The most rows the server answers at once.
    static let most = 50

    /// The reads of the rows, each of at most fifty.
    var requests: [APIRequest] {
        stride(from: 0, to: ids.count, by: Self.most).map { start in
            .get(
                "/transactions/selection",
                query: ids[start..<min(start + Self.most, ids.count)].map { ("id", $0) })
        }
    }

    /// The same rows after some were replaced: a posted transaction is never edited, so one that
    /// changed is carried by a new row.
    func following(_ replaced: [String: String]) -> TransactionSelection {
        TransactionSelection(ids: ids.map { replaced[$0] ?? $0 }, note: note)
    }
}
