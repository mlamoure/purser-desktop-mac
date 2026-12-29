import Foundation
import Synchronization
import Testing

@testable import PurserKit

/// What an administrator's session sent to the paths of the Users and Security panes.
final class SentRequests: Sendable {
    private let sent = Mutex<[APIRequest]>([])

    func add(_ request: APIRequest) { sent.withLock { $0.append(request) } }

    func requests(_ method: String, _ path: String) -> [APIRequest] {
        sent.withLock { $0.filter { $0.method == method && $0.path == path } }
    }

    func bodies(_ method: String, _ path: String) -> [JSONValue] {
        requests(method, path).compactMap {
            if case .json(let body) = $0.body { body } else { nil }
        }
    }
}

/// Runs `work` with an administrator signed in on synthetic data. `answers` replace the synthetic
/// server's, by path.
@MainActor func withAdministrator(
    answers: [String: SyntheticBackend.Handler] = [:],
    _ work: @MainActor (AppSession, SentRequests) async throws -> Void
) async throws {
    try await withMac { mac in
        let synthetic = SyntheticBackend(rows: 20)
        let sent = SentRequests()
        for path in [
            "/users", "/users/{id}/password-reset", "/users/{id}/oidc", "/config",
            "/config/network", "/auth/encryption-key", "/auth/encryption-key/ack",
            "/audit/activity", "/audit/export", "/audit/options",
        ] {
            let answer = answers[path] ?? synthetic.handler(of: path)!
            synthetic.answer(path) {
                sent.add($0)
                return try answer($0)
            }
        }
        let session = AppSession(connect: mac.launch(), synthetic: synthetic)
        session.start()
        await eventually("signed in") { session.person != nil }
        try await work(session, sent)
    }
}

/// Every way a value can end up in a line of a log.
func printed(_ value: Any) -> String {
    var dumped = ""
    dump(value, to: &dumped)
    return "\(value) \(String(reflecting: value)) \(dumped)"
}

let testValues = Values(locale: Locale(identifier: "en_US"), timeZone: .gmt)

/// The spaces a system formatter puts in a time, as plain ones.
func plainSpaces(_ text: String) -> String {
    text.replacing("\u{202F}", with: " ").replacing("\u{A0}", with: " ")
}
