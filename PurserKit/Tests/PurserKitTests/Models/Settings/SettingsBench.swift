import Foundation
import Testing

@testable import PurserKit

/// The panes' models on the synthetic server, one test at a time.
@Suite(.serialized) enum SettingsSuites {}

@MainActor struct SettingsBench {
    let synthetic: SyntheticSettings
    let server: SettingsServer

    init(member: Bool = false, change: (SyntheticBackend) -> Void = { _ in }) {
        let backend = SyntheticBackend(rows: 40)
        synthetic = backend.answerSettings(member ? .member : .administrator)
        change(backend)
        var server = SettingsServer(
            client: PurserClient(backend), reads: Reads(backend: backend, socket: nil),
            values: { .sample })
        server.isAdministrator = !member
        self.server = server
    }

    /// The last write, as method and path, and what it carried.
    var last: (call: String, body: JSONValue)? {
        synthetic.writes.last.map { ("\($0.method) \($0.path)", $0.json) }
    }
}
