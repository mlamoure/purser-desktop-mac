import Foundation

/// What a test or a builder asks of the app when it starts, through its environment.
///
/// Debug builds only. A release build does not read these variables and does not contain their
/// names, so nothing outside the app can start it on synthetic data or hand it a token.
///
/// | Variable | Meaning |
/// |---|---|
/// | `PURSER_SYNTHETIC` | `1`: answer from `SyntheticBackend`, without a server |
/// | `PURSER_SYNTHETIC_ROWS` | rows in its largest account (50,000 when not given) |
/// | `PURSER_SYNTHETIC_SCENE` | another household, by a `SyntheticScene`'s name |
/// | `PURSER_SYNTHETIC_AGENT` | its agent: `never` connected, `away`, or `manual`, which answers nothing |
/// | `PURSER_START` | the page to open, with what the web's address of it can say after it |
/// | `PURSER_APPEARANCE` | `light` or `dark`, whatever the Mac uses |
/// | `PURSER_TEST_LINK` | a connection link to take as already confirmed |
/// | `PURSER_TEST_REFRESH_TOKEN` | the refresh token that signs in to that server |
/// | `PURSER_TEST_UNPAIRED` | `1`: forget the paired server first, as on a new Mac |
public struct LaunchOptions: Sendable {
    public static let current = LaunchOptions(environment: ProcessInfo.processInfo.environment)

    public let synthetic: Bool
    public let rows: Int
    public let scene: SyntheticScene?
    public let syntheticAgent: String?
    public let start: String?
    public let appearance: String?
    public let testLink: String?
    public let testRefreshToken: String?
    public let testUnpaired: Bool

    static let defaultRows = 50_000

    init(environment: [String: String]) {
        #if DEBUG
            func value(_ name: String) -> String? {
                environment[name].flatMap { $0.isEmpty ? nil : $0 }
            }
            synthetic = value("PURSER_SYNTHETIC") == "1"
            rows =
                value("PURSER_SYNTHETIC_ROWS").flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil }
                ?? Self.defaultRows
            scene = value("PURSER_SYNTHETIC_SCENE").flatMap(SyntheticScene.init)
            syntheticAgent = value("PURSER_SYNTHETIC_AGENT")
            start = value("PURSER_START")
            appearance = value("PURSER_APPEARANCE")
            testLink = value("PURSER_TEST_LINK")
            testRefreshToken = value("PURSER_TEST_REFRESH_TOKEN")
            testUnpaired = value("PURSER_TEST_UNPAIRED") == "1"
        #else
            synthetic = false
            rows = Self.defaultRows
            scene = nil
            syntheticAgent = nil
            start = nil
            appearance = nil
            testLink = nil
            testRefreshToken = nil
            testUnpaired = false
        #endif
    }
}
