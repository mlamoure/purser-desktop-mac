/// Whether what the windows show stays current by itself.
public enum LiveStatus: Equatable, Sendable {
    /// No socket: not signed in, or synthetic data.
    case off
    case connecting
    case on
    case reconnecting
    /// The server answers, but the socket cannot be opened: a proxy refuses it, for example.
    case unavailable

    /// The sidebar's line.
    public var words: String {
        switch self {
        case .off: "Live updates: off"
        case .connecting: "Live updates: connecting"
        case .on: "Live updates: on"
        case .reconnecting: "Live updates: reconnecting"
        case .unavailable: "Live updates unavailable, refreshing every 30 seconds"
        }
    }
}

/// A row that a write changed.
public struct ChangedRow: Hashable, Sendable {
    /// The server's name for the kind of row, `transaction` for example.
    public let type: String
    public let id: String

    public init(type: String, id: String) {
        self.type = type
        self.id = id
    }
}

/// Which rows one write changed. It comes shortly before the reads that show the change.
public struct ChangeNotice: Sendable, Equatable {
    public let rows: [ChangedRow]
    /// The agent's name when an agent at work on a request made the change.
    public let agentName: String?
    /// The write changed too many rows to name them. Nothing glows then.
    public let isBulk: Bool

    public init(rows: [ChangedRow], agentName: String? = nil, isBulk: Bool = false) {
        self.rows = rows
        self.agentName = agentName
        self.isBulk = isBulk
    }
}
