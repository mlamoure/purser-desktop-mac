import Foundation

/// Every row that a list's filters match, in the list's order, with what the server adds them up
/// to. The table reads only the pages in view; paper and a file need all of them.
public struct WholeRegister: Sendable {
    public let rows: [RegisterTransaction]
    public let totals: SelectionTotals

    /// Rows kept coming or going while they were read. Nothing was made of what had been read.
    public struct Changed: LocalizedError {
        public var errorDescription: String? {
            "The transactions changed while Purser was reading them. Try again."
        }
    }

    /// As many as the server gives at once.
    static let page = 200
    private static let attempts = 3

    /// Reads them page by page, away from the main thread. `query` is the list's own, without order
    /// or page. `progress` is told how many were read, and of how many.
    ///
    /// The list can change between two pages. A read that has a row twice, or another number of rows
    /// than the server counts at the end, is begun again.
    @concurrent public static func read(
        client: PurserClient, query: [(String, String)], order: RegisterOrder,
        progress: @Sendable (_ read: Int, _ total: Int) async -> Void = { _, _ in }
    ) async throws -> WholeRegister {
        for _ in 0..<attempts {
            guard let rows = try await rows(client, query, order, progress) else { continue }
            let totals = try await client.get(
                SelectionTotals.request(.allExcept([]), query: query), as: SelectionTotals.self)
            if totals.count == rows.count { return WholeRegister(rows: rows, totals: totals) }
        }
        throw Changed()
    }

    /// Nil when a row came twice: others moved.
    private static func rows(
        _ client: PurserClient, _ query: [(String, String)], _ order: RegisterOrder,
        _ progress: @Sendable (Int, Int) async -> Void
    ) async throws -> [RegisterTransaction]? {
        var rows: [RegisterTransaction] = []
        var seen = Set<String>()
        var total = 0
        var cursor: String?
        repeat {
            try Task.checkCancellation()
            var items = query + order.query + [("limit", String(page))]
            if let cursor {
                items += [("after", cursor), ("include_total", "false")]
            } else {
                items.append(("offset", String(rows.count)))
            }
            let answer = try await client.get(
                .get("/transactions", query: items), as: RegisterPage.self)
            total = answer.total ?? total
            for row in answer.items {
                guard seen.insert(row.id).inserted else { return nil }
                rows.append(row)
            }
            await progress(rows.count, total)
            if answer.items.isEmpty { break }
            cursor = order.isUsual ? answer.nextCursor : nil
        } while cursor != nil || rows.count < total
        return rows
    }
}
