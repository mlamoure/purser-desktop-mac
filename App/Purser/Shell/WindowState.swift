import AppKit
import PurserKit

/// What a window is brought back to: ids and layout only.
struct WindowState: Codable, Equatable {
    struct Place: Codable, Equatable {
        var route: Route
        /// What the page saved of itself.
        var page: Data?
    }

    var place: Place
    var back: [Place] = []
    var forward: [Place] = []
    /// The sidebar's folded groups.
    var folded: Set<String> = []
    var hidesSidebar = false
    var sidebarWidth: CGFloat?
    var showsAgent = false
    // What is added later is optional: a window that an earlier version saved does not have it.
    var agentWidth: CGFloat?
    /// How far down the sidebar is.
    var sidebarTop: CGFloat?

    // The system brings these back by itself after a quit. They are for a sign-in that ended.
    var frame: String?
    var isFullScreen: Bool?
    /// Windows with the same number were tabs of one window, in the order of `tabIndex`.
    var tabGroup: Int?
    var tabIndex: Int?

    init(_ route: Route) { place = Place(route: route) }
}

/// The windows that were open when the server ended the sign-in, until the next one. A person who
/// signs out leaves none.
struct ClosedWindows: Codable, Equatable {
    /// Where they were signed in: `MainWindows.name(of:)`. Another server has other accounts, so its
    /// windows start anew.
    var server: String?
    /// Back to front.
    var windows: [WindowState]

    private static let key = "ClosedWindows"

    func save(to preferences: UserDefaults) {
        preferences.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }

    static func forget(in preferences: UserDefaults) { preferences.removeObject(forKey: key) }

    /// Reads them once.
    static func take(server: String?, from preferences: UserDefaults) -> [WindowState] {
        guard let data = preferences.data(forKey: key) else { return [] }
        forget(in: preferences)
        let closed = try? JSONDecoder().decode(ClosedWindows.self, from: data)
        return closed?.server == server ? closed?.windows ?? [] : []
    }
}
