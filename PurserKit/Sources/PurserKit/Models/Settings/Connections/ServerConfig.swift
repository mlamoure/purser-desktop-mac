import Foundation

/// The server's settings, which only an administrator may read and change.
public struct ServerConfig: Hashable, Sendable {
    let answer: JSONValue
    var values: JSONValue { answer["values"] ?? [:] }

    init(_ answer: JSONValue) { self.answer = answer }

    public var schedule: SyncTimes? { SyncTimes(values["sync_schedule"]) }
    public var staleDays: Int? { values.number("feed_stale_days") }
    /// A changed schedule applies at once, without the server's worker starting again.
    public var reschedulesAtOnce: Bool { answer["sync_reschedule_live"] != .bool(false) }
    /// The server has Plaid switched on.
    public var hasPlaid: Bool { answer.flag("plaid_enabled") }
    public var reviewsUncategorized: Bool { values.flag("review_uncategorized") }

    static let path = "/config"

    static func change(_ changes: JSONValue) -> APIRequest { .json("PUT", path, changes) }
}
