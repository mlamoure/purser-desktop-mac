import Foundation
import Network
import Synchronization

/// The one live socket of a sign-in, which every window reads through. `Reads` opens it and keeps
/// it open.
public final class LiveSocket: Sendable {
    let link: any LiveLink
    /// Says when to connect anew: the device woke up, or it is on another network.
    let disruptions: @Sendable () -> AsyncStream<Void>

    public convenience init(grant: Grant) {
        self.init(link: grant, disruptions: Self.systemDisruptions)
    }

    init(link: any LiveLink, disruptions: @escaping @Sendable () -> AsyncStream<Void>) {
        self.link = link
        self.disruptions = disruptions
    }

    /// After either, an open socket can be dead without a word from the system.
    private static func systemDisruptions() -> AsyncStream<Void> {
        /// What makes a network another one.
        struct Place: Equatable {
            let isUsable: Bool
            let interfaces: [String]
            let gateways: [NWEndpoint]
        }
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { found in
            let monitor = NWPathMonitor()
            let last = Mutex<Place?>(nil)
            monitor.pathUpdateHandler = { path in
                let place = Place(
                    isUsable: path.status == .satisfied,
                    interfaces: path.availableInterfaces.map(\.name), gateways: path.gateways)
                let before = last.withLock { last in
                    defer { last = place }
                    return last
                }
                // The first path is the one the socket opens on.
                if let before, before != place, place.isUsable { found.yield() }
            }
            monitor.start(queue: .global(qos: .utility))
            let wakes = Task {
                for await _ in WakeNotice.system.notices() { found.yield() }
            }
            found.onTermination = { _ in
                monitor.cancel()
                wakes.cancel()
            }
        }
    }
}

/// What the driver needs of a sign-in. `Grant` is the one there is; tests have others.
protocol LiveLink: Sendable {
    /// Opens a socket. It carries no token.
    func open() throws -> any LiveChannel
    func credential() async throws -> Credential
    func unauthorized(generation: Int) async throws -> Credential
    /// The current credential, then every newer one. Nil says the sign-in is over.
    var credentials: AsyncStream<Credential?> { get }
}

/// One open socket.
protocol LiveChannel: Sendable {
    func send(_ text: String) async throws
    /// Throws once the socket is closed, by either side.
    func receive() async throws -> String
    func close()
    var closeCode: Int? { get }
    /// The HTTP status of the answer to opening it: 101 when it opened.
    var status: Int? { get }
}

extension ServerSocket: LiveChannel {}

extension Grant: LiveLink {
    func open() throws -> any LiveChannel { try webSocket(path: LiveProtocol.path) }
}
