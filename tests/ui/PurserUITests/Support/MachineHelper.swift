import Foundation
import Network

/// The test machine's own helper (tests/ui/vm/saved_state.py), which reaches what a test cannot from
/// its sandbox. It answers each connection to a port with a text.
enum MachineHelper: UInt16 {
    /// All that macOS has saved for the app's windows.
    case savedState = 8445
    /// Removes that and the app's preferences.
    case forget = 8446

    func ask() throws -> String {
        let port = NWEndpoint.Port(rawValue: rawValue)!
        let connection = NWConnection(host: "127.0.0.1", port: port, using: .tcp)
        let result = Handoff<Result<Data, any Error>>()
        nonisolated(unsafe) var all = Data()
        @Sendable func receive() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) {
                data, _, isDone, error in
                if let data { all.append(data) }
                if let error { return result.give(.failure(error)) }
                isDone ? result.give(.success(all)) : receive()
            }
        }
        connection.start(queue: .global())
        receive()
        defer { connection.cancel() }
        guard let data = try result.take(seconds: 30)?.get() else {
            throw SuiteServer.Failure("the machine's helper did not answer")
        }
        let text = String(decoding: data, as: UTF8.self)
        if text.hasPrefix("# failed") { throw SuiteServer.Failure(text) }
        return text
    }
}
