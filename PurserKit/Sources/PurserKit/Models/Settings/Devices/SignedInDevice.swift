import Foundation

/// A browser or an app that is signed in to Purser.
public struct SignedInDevice: Hashable, Sendable, Identifiable, Decodable {
    public let id: String
    /// What signed in: `Purser for Mac`.
    public let client: String
    /// What the person calls it.
    public let name: String
    public let email: String
    public let signedIn: Date
    public let lastUsed: Date?
    /// This Mac's own sign-in.
    public let isThisMac: Bool

    private enum CodingKeys: String, CodingKey {
        case id
        case client = "client_name"
        case name = "device_name"
        case email = "user_email"
        case signedIn = "created_at"
        case lastUsed = "last_used_at"
        case isThisMac = "is_current"
    }

    /// The button that ends its sign-in.
    public var endsWith: String { isThisMac ? "Sign Out" : "Revoke" }

    /// The question before it is signed out. An administrator sees whose it is.
    public func question(forAdministrator isAdministrator: Bool) -> String {
        "Sign out \(client) on \(name)\(isAdministrator ? " (\(email))" : "")?"
    }
}

/// Settings › Devices, in the web's words.
public enum DeviceWords {
    public static let none = "No signed-in devices."
    public static let thisMac = "this Mac"
    public static let nameLimit = 100
    public static let consequence = "It must sign in again to reach Purser."
    public static let failed = "Could not sign it out"

    public static func help(forAdministrator isAdministrator: Bool) -> String {
        "Every browser and app signed in to Purser\(isAdministrator ? ", for every user" : " as you")"
            + ". Signing one out ends its access at once; it must sign in again. An app you allow "
            + "has your account permissions"
            + (isAdministrator
                ? ", including changing server settings, managing users and creating API tokens. "
                : ". ")
            + "Older app sign-ins keep their original limits until you sign in again."
    }

    public static let connectHelp =
        "To use a Purser app on another computer or a phone, scan this code or open the link "
        + "there. The app then signs in to Purser in your browser."
    public static let codeName = "QR code of the connection link"
}
