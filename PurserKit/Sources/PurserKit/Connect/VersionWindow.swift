import Foundation

/// A Purser release, `YYYY.M.PATCH`.
struct CalVer: Comparable, CustomStringConvertible, Sendable {
    let year: Int
    let month: Int
    let patch: Int

    /// Nil for anything but `YYYY.M.PATCH`, with or without a leading `v`.
    init?(_ text: String) {
        let parts = text.trimmingPrefix("v").split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { part -> Int? in
            let digits = part.utf8.allSatisfy { (48...57).contains($0) }
            return digits && (part == "0" || !part.hasPrefix("0")) ? Int(part) : nil
        }
        guard parts.count == 3, numbers.count == 3, (1000...9999).contains(numbers[0]),
            (1...12).contains(numbers[1])
        else { return nil }
        (year, month, patch) = (numbers[0], numbers[1], numbers[2])
    }

    var description: String { "\(year).\(month).\(patch)" }

    static func < (a: CalVer, b: CalVer) -> Bool {
        (a.year, a.month, a.patch) < (b.year, b.month, b.patch)
    }
}

/// Whether this app and a server work together. A server accepts its own release's app and those
/// back to the oldest it names; it does not enforce that, so the app does.
enum VersionWindow: Equatable {
    /// `update` is the server's release when it is ahead of this app.
    case supported(update: CalVer?)
    case updateApp(app: CalVer, server: CalVer)
    case updateServer(app: CalVer, server: CalVer)
    /// A release is missing or cannot be read, so nothing can be compared.
    case unreadable(app: String, server: String?)

    init(app: String, server: String?, oldestClient: String?) {
        guard let server, let theirs = CalVer(server), let ours = CalVer(app),
            // A server that names no oldest app accepts only its own release.
            let oldest = CalVer(oldestClient ?? server)
        else {
            self = .unreadable(app: app, server: server)
            return
        }
        if ours > theirs {
            self = .updateServer(app: ours, server: theirs)
        } else if ours >= oldest {
            self = .supported(update: ours < theirs ? theirs : nil)
        } else {
            self = .updateApp(app: ours, server: theirs)
        }
    }

    /// Which side needs an update. Nil when they work together.
    var refusal: String? {
        switch self {
        case .supported: nil
        case .updateApp(let app, let server):
            "This server runs Purser \(server), which no longer accepts this app (\(app)). "
                + "Update Purser for Mac to \(server)."
        case .updateServer(let app, let server):
            "This app (\(app)) needs Purser \(app) on the server, which runs \(server). "
                + "Update Purser on the server to \(app)."
        case .unreadable(let app, nil):
            "This server does not say which Purser release it runs. "
                + "Update Purser on the server to \(app)."
        case .unreadable(let app, .some):
            "This server reports a Purser release this app cannot read. "
                + "Purser for Mac \(app) needs Purser \(app) on the server."
        }
    }
}

/// Why an app and a server do not work together, for the person who has to update one of them.
public struct VersionProblem: Equatable, Sendable {
    /// Says which side needs an update, and to which release.
    public let sentence: String
    /// This app's release.
    public let app: String
    /// The server's. Nil when it gave none, or none that can be read.
    public let server: String?
    /// The app is the side to update.
    public let updatesApp: Bool

    /// Nil when they work together.
    init?(_ window: VersionWindow) {
        guard let refusal = window.refusal else { return nil }
        sentence = refusal
        switch window {
        case .supported: return nil
        case .updateApp(let app, let server):
            (self.app, self.server, updatesApp) = ("\(app)", "\(server)", true)
        case .updateServer(let app, let server):
            (self.app, self.server, updatesApp) = ("\(app)", "\(server)", false)
        case .unreadable(let app, _): (self.app, server, updatesApp) = (app, nil, false)
        }
    }
}
