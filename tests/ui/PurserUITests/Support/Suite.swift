import Darwin
import Foundation

/// What the harness tells the tests about the machine and the server they run against.
struct SuiteConfiguration: Decodable, Sendable {
    let system: String
    /// The connection link to the server on the suite's own Purser authority.
    let link: String
    /// The same server with a certificate from an authority the machine does not know, and a link
    /// that claims the system trusts it: the app must refuse it. macOS lets no script add a
    /// trusted authority, so the accepted case is for a test in `PurserKit`, not here.
    let publicLink: String
    let controlKey: String
    /// Both of the suite's Purser authorities (PEM): the tests must reach the server's controls
    /// after `.swapAuthority` too.
    let authorities: [String]
    let email: String
    let password: String
    /// Set by `scripts/capture`: every variant is captured, not only the current one.
    let capturing: Bool
    /// Set by `scripts/capture --audit`: each picture's screen is audited too, and the window keeps
    /// its size.
    let auditing: Bool
    /// The display setting the machine was given, by its name in `run.py`.
    let setting: String?

    enum Missing: LocalizedError {
        case notInTestMachine

        var errorDescription: String? {
            "UI tests run only inside a test machine. Use scripts/ui, which starts one."
        }
    }

    /// Fails anywhere but in a virtual machine that the harness prepared, before a test can start
    /// the app: a UI test must never take over a person's desktop.
    static func load() throws -> SuiteConfiguration {
        var virtual: Int32 = 0
        var size = MemoryLayout<Int32>.size
        sysctlbyname("kern.hv_vmm_present", &virtual, &size, nil, 0)
        guard virtual == 1,
            let text = ProcessInfo.processInfo.environment["PURSER_SUITE"]
        else { throw Missing.notInTestMachine }
        return try JSONDecoder().decode(SuiteConfiguration.self, from: Data(text.utf8))
    }
}

/// What a test can make the synthetic server do.
enum SuiteControl: Sendable {
    /// The server presents another Purser authority, as a reinstalled one does.
    case swapAuthority
    /// Ends `.swapAuthority`. The harness also does this after every test.
    case restoreAuthority
    /// The device with this refresh token loses its access, also when its app has replaced the
    /// token. For the app of the test itself there is `revokeDevice()`. The server can revoke every
    /// device too, which no test may do: another test machine uses the same server.
    case revoke(String)
    /// The live connections close, as when the server restarts.
    case dropSockets
    /// Live connections are refused, or accepted again.
    case refuseSockets(Bool)
    /// A pending transaction appears that the app did not make. Removed after the test.
    case agentWrite(payee: String = "Fourth Coffee", amount: String = "-12.34")
    /// Any other control of the stub, by its name there.
    case named(String, [String: String])

    var request: (name: String, body: [String: Any]) {
        switch self {
        case .swapAuthority: ("authority", ["action": "swap"])
        case .restoreAuthority: ("authority", ["action": "restore"])
        case .revoke(let token): ("live", ["action": "revoke", "token": token])
        case .dropSockets: ("live", ["action": "drop"])
        case .refuseSockets(let on): ("live", ["action": "refuse", "on": on])
        case .agentWrite(let payee, let amount):
            ("write", ["agent": true, "payee": payee, "amount": amount])
        case .named(let name, let body): (name, body)
        }
    }
}
