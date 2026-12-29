import Foundation
import Testing

@testable import PurserKit

/// The app over the synthetic server, signed in as an administrator or a member.
@MainActor struct SettingsApp {
    let session: AppSession
    let server: SyntheticSettings
}

@MainActor func withSettings(
    _ person: SyntheticSettings.Person = .administrator,
    _ work: (SettingsApp) async throws -> Void
) async throws {
    try await withMac { mac in
        let backend = SyntheticBackend(rows: 20)
        let server = backend.answerSettings(person)
        let session = AppSession(connect: mac.launch(), synthetic: backend)
        session.start()
        await eventually("knows the person") { session.person != nil }
        try await work(SettingsApp(session: session, server: server))
    }
}
