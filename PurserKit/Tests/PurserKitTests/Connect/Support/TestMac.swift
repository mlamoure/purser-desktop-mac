import Foundation
import Testing

@testable import PurserKit

/// One Mac: its preferences and its Keychain outlive each launch.
@MainActor final class TestMac {
    let store = MemoryStore()
    private(set) var preferences = MemoryDefaults()
    /// What the browser does with the address it is given.
    var browser: (URL) -> Void = { _ in }

    /// As after its preferences were deleted.
    func forget() { preferences = MemoryDefaults() }

    func launch(version: String = TestPurser.version) -> ConnectFlow {
        ConnectFlow(
            store: store, openURL: { [self] in browser($0) }, preferences: preferences,
            appVersion: version)
    }

    /// A browser where the person signs in and allows the device, or answers otherwise.
    func browserAnswers(_ purser: TestPurser, _ answer: String? = nil) {
        let issuer = purser.address
        browser = { url in
            let items =
                URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let value = { (name: String) in items.first { $0.name == name }?.value ?? "" }
            let answer = answer ?? "code=\((try? purser.authorize(url)) ?? "none")"
            let back =
                "\(value("redirect_uri"))?\(answer)&state=\(value("state"))&iss=\(issuer)"
            Task { _ = try? await visit(back) }
        }
    }
}

@MainActor func withMac(_ work: (TestMac) async throws -> Void) async throws {
    let mac = TestMac()
    try await work(mac)
}

@MainActor func signedIn(_ mac: TestMac, _ purser: TestPurser) async throws -> ConnectFlow {
    mac.browserAnswers(purser)
    let flow = mac.launch()
    flow.open(purser.pinnedLink)
    await eventually("asks to confirm") { if case .confirm = flow.step { true } else { false } }
    flow.trustServer(try purser.link())
    #expect(flow.step == .signIn(problem: nil))
    flow.signIn()
    await eventually("signs in") { flow.step == .signedIn }
    return flow
}

/// The sentence a step carries.
@MainActor func problem(_ flow: ConnectFlow) -> String? {
    switch flow.step {
    case .link(let problem), .signIn(let problem): problem?.sentence
    case .offline(let problem): problem.sentence
    default: nil
    }
}
