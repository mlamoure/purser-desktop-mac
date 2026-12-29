import Foundation

/// The app's version: the CalVer (`YYYY.M.PATCH`) of the server release it supports.
public enum AppVersion {
    /// The running app's version. A process that is not the app (a test runner) has none of its
    /// own, and gets `0.0.0` when its bundle names no version.
    public static var current: String {
        version(in: .main) ?? "0.0.0"
    }

    static func version(in bundle: Bundle) -> String? {
        bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }
}
