import PurserAPI

/// What the Overview says around the first items of Needs attention: how much waits, and a line for
/// what was done without asking. The words and counts are the server's.
public struct AttentionPreview: Hashable, Sendable {
    /// "2 problems", "3 to decide". Only what counts.
    public struct Badge: Hashable, Sendable {
        public let text: String
        public let isProblem: Bool
    }

    /// "Done for you · 1 confirmed automatically", and the server's key for that type.
    public struct Done: Hashable, Sendable {
        public let type: String
        public let text: String
    }

    public let badges: [Badge]
    /// "See All 16", for when some of it is not shown.
    public let seeAll: String
    public let done: [Done]
    /// Said when nothing waits: "All clear."
    public let clearLine: String?

    /// How many items it shows.
    public static let shown = 3

    init(_ summary: Components.Schemas.AttentionSummaryOut) {
        typealias Level = Components.Schemas.AttentionLevelOut
        func level(_ key: Level.KeyPayload.Value1Payload) -> Level? {
            summary.levels.first { $0.key.value1 == key }
        }
        badges = [level(.problem), level(.decide)].compactMap(\.self).filter { $0.counted > 0 }
            .map {
                let isProblem = $0.key.value1 == .problem
                let words =
                    isProblem ? $0.counted == 1 ? "problem" : "problems" : $0.title.lowercased()
                return Badge(text: "\($0.counted.formatted()) \(words)", isProblem: isProblem)
            }
        let isSomethingLeft = summary.types.contains {
            $0.count > 0 && ($0.level.value1 == .problem || $0.level.value1 == .decide)
        }
        clearLine =
            summary.counted > 0
            ? nil : isSomethingLeft ? "Nothing new needs a decision." : "All clear."
        seeAll = "See All" + (summary.counted > 0 ? " \(summary.counted.formatted())" : "")
        let title = level(.done)?.title
        done = summary.types.filter { $0.level.value1 == .done && $0.count > 0 }.map {
            Done(
                type: $0.key,
                text: [title, "\($0.count.formatted()) \($0.title.lowercased())"]
                    .compactMap(\.self).joined(separator: " · "))
        }
    }
}
