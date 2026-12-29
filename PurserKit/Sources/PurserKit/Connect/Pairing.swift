import Foundation

#if !os(macOS)
    import UIKit
#endif

/// The server this app is paired with, kept in the app's preferences. It holds no secret: the
/// sign-in is in the Keychain.
struct Pairing: Equatable {
    var link: ConnectLink
    var deviceName: String

    private static let key = "PairedServer"

    /// Nil when there is none. One that cannot be read counts as none, so the person pairs again.
    ///
    /// Only what this app stored itself counts. `UserDefaults` also finds a key in the launch
    /// arguments, before the app's own, and in the preferences that every app shares. Whoever sets
    /// one there would choose the server that is sent the stored sign-in.
    static func load(from preferences: UserDefaults) -> Pairing? {
        // The name the system stores an app's own preferences under.
        let own = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
        guard let stored = preferences.persistentDomain(forName: own)?[key] as? [String: String],
            let address = stored["address"], let server = try? ServerAddress(address),
            let deviceName = stored["deviceName"]
        else { return nil }
        switch (stored["trust"], stored["fingerprint"].map(Fingerprint.init)) {
        case ("pinned", .some(.some(let pin))):
            return Pairing(
                link: ConnectLink(server: server, trust: .pinned(pin)), deviceName: deviceName)
        case ("system", .none):
            return Pairing(
                link: ConnectLink(server: server, trust: .system), deviceName: deviceName)
        default:
            // Never a weaker trust than the one that was stored.
            return nil
        }
    }

    func save(to preferences: UserDefaults) {
        var stored = [
            "address": link.server.origin, "trust": "system", "deviceName": deviceName,
        ]
        if let pin = link.pin {
            stored["trust"] = "pinned"
            stored["fingerprint"] = "sha256:\(pin.hex)"
        }
        preferences.set(stored, forKey: Self.key)
    }

    static func forget(in preferences: UserDefaults) {
        preferences.removeObject(forKey: key)
    }
}

/// The name this device has in the server's Signed-in devices.
enum DeviceName {
    @MainActor static var standard: String {
        #if os(macOS)
            let name = clean(Host.current().localizedName ?? "")
            return name.isEmpty ? "Mac" : name
        #else
            // "iPhone" or "iPad", unless Apple lets the app read the person's own name for it.
            let name = clean(UIDevice.current.name)
            return name.isEmpty ? UIDevice.current.model : name
        #endif
    }

    /// As the server stores it: one line, single spaces, at most 100 characters.
    static func clean(_ name: String) -> String {
        let line = name.unicodeScalars.map { scalar in
            CharacterSet.controlCharacters.contains(scalar) ? " " : String(scalar)
        }.joined()
        let words = line.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(words.prefix(100)).trimmingCharacters(in: .whitespaces)
    }
}
