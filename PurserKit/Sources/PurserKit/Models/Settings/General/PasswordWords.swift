import Foundation

/// Changing one's own password, in the web's words.
public enum PasswordWords {
    public static let minimum = 8
    public static let ssoOnly =
        "You sign in through SSO, so you have no Purser password to change."
    public static let help =
        "This ends every sign-in, also this Mac's: Purser opens your browser to sign in again. "
        + "Your API tokens keep working: revoke any you do not recognize."
    public static let forgot = "Never chose a password, or forgot it?"
    /// `oneTimeCode` ends the sentence, and opens the sheet that takes the code.
    public static let administrator = "An administrator can give you a"
    public static let oneTimeCode = "one-time code"

    /// Why the password cannot be changed yet. Nil when it can.
    public static func hint(current: String, new: String, again: String) -> String? {
        if current.isEmpty { return "Enter your current password." }
        // The server counts code points.
        if new.unicodeScalars.count < minimum {
            return "The new password needs at least \(minimum) characters."
        }
        return new == again ? nil : "The two new passwords are not the same."
    }

    /// `others` are the sign-ins that ended besides this one.
    public static func changed(others: Int) -> String {
        switch others {
        case ...0: "Password changed."
        case 1: "Password changed. 1 other sign-in was signed out."
        default: "Password changed. \(others) other sign-ins were signed out."
        }
    }
}
