import Foundation

/// What Purser's own public address says about the reverse proxy in front of it.
///
/// The server names itself in its discovery document by the address and scheme a request came with,
/// and takes those from a proxy's headers only when it trusts the proxy. So this asks for that
/// document alone, which is public: this app's sign-in is for the server it is connected to, and is
/// never sent to another address.
public enum ProxyCheck: Hashable, Sendable {
    /// Purser knows that it was reached at its public address, so it applied the proxy's headers.
    case trusted
    /// Purser takes the connection for plain HTTP: it applied no header of the proxy.
    case notApplied
    /// It applied them, but names itself by another address than the one that was asked: its host,
    /// and its port when that is not 443.
    case otherAddress(String)
    /// The address gave no answer to check, in a sentence's words.
    case failed(String)

    /// Asks at `publicURL`, whose certificate this Mac itself must trust.
    static func ask(
        _ publicURL: String, appVersion: String = AppVersion.current,
        connect: (ConnectLink) -> ServerConnection = { ServerConnection($0) }
    ) async throws -> ProxyCheck {
        guard let address = try? ServerAddress(publicURL) else {
            return .failed("it is not an https address")
        }
        let link = ConnectLink(server: address, trust: .system)
        do {
            _ = try await connect(link).discover(appVersion: appVersion)
            return .trusted
        } catch {
            return try result(of: error)
        }
    }

    static func result(of error: any Error) throws -> ProxyCheck {
        switch error {
        case is CancellationError: throw error
        // These are found only after the server's name for itself was right.
        case DiscoveryProblem.version, DiscoveryProblem.noPKCE, DiscoveryProblem.otherEndpoint:
            .trusted
        case DiscoveryProblem.plainIssuer: .notApplied
        case DiscoveryProblem.otherIssuer(let issuer): .otherAddress(issuer.hostLine)
        case DiscoveryProblem.unreadableIssuer:
            .failed("what it gives as its own address is not one")
        case DiscoveryProblem.notPurser: .failed("what answers there is not Purser")
        case PurserError.unreachable(let reason): .failed(reason)
        case PurserError.untrusted(let reason):
            .failed("this Mac does not trust its certificate: \(reason)")
        case PurserError.localNetworkDenied:
            .failed("macOS does not let Purser reach devices on the local network")
        default: .failed("its answer could not be read")
        }
    }
}
