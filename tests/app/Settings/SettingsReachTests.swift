import AppKit
import SwiftUI
import Testing

@testable import PurserKit

/// What General says when the app came through a proxy that Purser was not told about.
@MainActor @Suite(.serialized) struct SettingsReachTests {
    init() { Spoken.start() }

    /// Paired with a made-up address, and answered by the synthetic server.
    private func session(_ link: String) async throws -> AppSession {
        let preferences = MemoryDefaults()
        Pairing(link: try ConnectLink(parsing: link), deviceName: "Mac").save(to: preferences)
        let backend = SyntheticBackend(rows: 20)
        let network = try Coding.decoder.decode(
            JSONValue.self, from: SyntheticBackend.fixture("Settings/network"))
        backend.answer("/config/network") { _ in
            try .synthetic(
                network.with([
                    "reach": "home_network", "public_url": "http://192.0.2.10:8000",
                    "public_url_is_local": false, "via_proxy": true, "forwarded_trusted": true,
                    "request_host": "ledger.example.com", "request_host_accepted": false,
                ]))
        }
        let session = AppSession(
            connect: ConnectFlow(
                store: MemoryStore(), openURL: { _ in }, preferences: preferences,
                appVersion: "2027.1.0"),
            synthetic: backend)
        session.start()
        #expect(await happens { session.person != nil })
        return session
    }

    /// What VoiceOver finds in General once the server's settings are read.
    private func general(_ link: String) async throws -> [String] {
        let pane = GeneralPane(session: try await session(link))
        let controller = SettingsPaneController(
            place: pane.place, follow: pane.follow, content: GeneralPaneView(pane: pane))
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        pane.follow(true)
        var said: [String] = []
        #expect(
            await happens {
                window.contentView?.layoutSubtreeIfNeeded()
                said = Spoken.all(in: window.contentView).map(\.label)
                return pane.settings.network != nil && said.contains { $0.contains("Grafana") }
            })
        return said
    }

    @Test func theLineToSetCanBeCopied() async throws {
        #expect(try await general("https://ledger.example.com").contains("Copy Line"))
        // Purser's own certificate: no proxy stands between.
        let pin = String(repeating: "0", count: 64)
        let own = "purser://connect?url=https://ledger.example.com&fp=sha256:\(pin)"
        #expect(try await !general(own).contains("Copy Line"))
    }
}
