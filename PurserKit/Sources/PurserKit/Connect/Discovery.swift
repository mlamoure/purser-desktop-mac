import Foundation

/// What the server says about itself before anyone signs in (RFC 8414), checked.
struct ServerMetadata: Sendable {
    /// Paths and queries on the server, never another address.
    let authorize: String
    let token: String
    let revoke: String
    let version: String
}

/// Why a server that answered is not one to sign in to.
enum DiscoveryProblem: Error, Equatable {
    /// It answered, but not as a Purser server does.
    case notPurser
    /// Its own name for itself is another address.
    case otherIssuer(ServerAddress)
    /// Its own name for itself starts with `http://`, for example behind a proxy it does not trust.
    case plainIssuer
    /// Its own name for itself is no address. What it says instead is never shown: any web page can
    /// open a link to a server, and the text would stand there as Purser's own.
    case unreadableIssuer
    /// An address it gave for signing in is on another server.
    case otherEndpoint
    /// It does not offer PKCE with S256.
    case noPKCE
    /// The app and the server are too far apart.
    case version(VersionProblem)
}

extension ServerConnection {
    /// Reads and checks the server's discovery document. `appVersion` is this app's own.
    func discover(appVersion: String) async throws -> ServerMetadata {
        struct Document: Decodable {
            let issuer: String
            let authorize: String
            let token: String
            let revoke: String
            let challengeMethods: [String]?
            let version: String?
            let oldestClient: String?

            enum CodingKeys: String, CodingKey {
                case issuer
                case authorize = "authorization_endpoint"
                case token = "token_endpoint"
                case revoke = "revocation_endpoint"
                case challengeMethods = "code_challenge_methods_supported"
                case version = "purser_version"
                case oldestClient = "purser_oldest_client_version"
            }
        }
        let answer = try await send(
            .get("/.well-known/oauth-authorization-server"), timeout: 15)
        if (300..<500).contains(answer.status) { throw DiscoveryProblem.notPurser }
        if let refusal = PurserError(answer) { throw refusal }
        guard let document = try? answer.decode(Document.self) else {
            throw DiscoveryProblem.notPurser
        }
        do {
            let issuer = try ServerAddress(document.issuer)
            if issuer != link.server { throw DiscoveryProblem.otherIssuer(issuer) }
        } catch LinkProblem.plainHTTP {
            throw DiscoveryProblem.plainIssuer
        } catch is LinkProblem {
            throw DiscoveryProblem.unreadableIssuer
        }
        if document.challengeMethods?.contains("S256") != true {
            throw DiscoveryProblem.noPKCE
        }
        let window = VersionWindow(
            app: appVersion, server: document.version,
            oldestClient: document.oldestClient)
        if let problem = VersionProblem(window) { throw DiscoveryProblem.version(problem) }
        return ServerMetadata(
            authorize: try target(document.authorize),
            token: try target(document.token),
            revoke: try target(document.revoke),
            version: document.version ?? "")
    }

    private func target(_ endpoint: String) throws -> String {
        guard (try? ServerAddress(endpoint)) == link.server,
            let parts = URLComponents(string: endpoint), parts.percentEncodedPath.hasPrefix("/"),
            parts.percentEncodedQuery == nil
        else { throw DiscoveryProblem.otherEndpoint }
        return parts.percentEncodedPath
    }
}
