import CryptoKit
import Foundation
import Security

/// This app, as the server knows it.
let oauthClientID = "purser-mac"

/// The one-time values of one sign-in (RFC 7636).
struct PKCE: Sendable, Redacted {
    let verifier: String
    let state: String
    var challenge: String { Self.challenge(for: verifier) }

    init() throws {
        verifier = try Self.random(32)
        state = try Self.random(16)
    }

    static func challenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    private static func random(_ count: Int) throws -> String {
        var bytes = Data(count: count)
        let status = bytes.withUnsafeMutableBytes {
            SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!)
        }
        guard status == errSecSuccess else { throw KeychainFailure(status: status) }
        return base64URL(bytes)
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
    }
}

/// What the token endpoint gives out.
struct IssuedTokens: Decodable, Sendable, Redacted {
    let accessToken: String
    let refreshToken: String
    /// In seconds, for the access token.
    let expiresIn: Int

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
    }
}

/// Prints as its type's name, so a token cannot reach a log or an error by being described.
protocol Redacted: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {}

extension Redacted {
    public var description: String { "\(Self.self)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }
}

extension ServerConnection {
    /// The page the browser opens to sign in.
    func authorizeURL(
        _ metadata: ServerMetadata, pkce: PKCE, redirectURI: String, deviceName: String
    ) throws -> URL {
        let request = APIRequest.get(
            metadata.authorize,
            query: [
                ("response_type", "code"), ("client_id", oauthClientID),
                ("redirect_uri", redirectURI), ("code_challenge", pkce.challenge),
                ("code_challenge_method", "S256"), ("state", pkce.state),
                ("device_name", deviceName),
            ])
        return try link.server.url(request.target)
    }

    func exchange(
        code: String, pkce: PKCE, redirectURI: String, at metadata: ServerMetadata
    ) async throws -> IssuedTokens {
        try await tokens(
            metadata,
            [
                ("grant_type", "authorization_code"), ("code", code),
                ("code_verifier", pkce.verifier), ("redirect_uri", redirectURI),
            ])
    }

    /// Only `Grant` calls this, and never twice with one token: the server ends a sign-in whose
    /// spent refresh token comes back.
    func refresh(_ refreshToken: String, at metadata: ServerMetadata) async throws -> IssuedTokens {
        try await tokens(
            metadata, [("grant_type", "refresh_token"), ("refresh_token", refreshToken)])
    }

    func revoke(_ token: String, at metadata: ServerMetadata) async throws {
        let answer = try await form(
            metadata.revoke, [("token", token), ("token_type_hint", "refresh_token")])
        if let refusal = PurserError(answer) { throw refusal }
    }

    private func tokens(
        _ metadata: ServerMetadata, _ fields: [(String, String)]
    ) async throws -> IssuedTokens {
        struct Refusal: Decodable {
            let error: String
        }
        let answer = try await form(metadata.token, fields)
        if answer.status == 200 {
            guard let tokens = try? answer.decode(IssuedTokens.self) else {
                throw PurserError.unreadable("the sign-in answer")
            }
            return tokens
        }
        // Only the error's name is kept: the rest of the answer could repeat what was sent.
        let code = (try? answer.decode(Refusal.self))?.error
        if code == "invalid_grant" { throw PurserError.signedOut("") }
        throw PurserError.refused(
            status: answer.status, code: code == "invalid_client" ? code : nil, message: "",
            retryAfter: answer.retryAfter)
    }

    private func form(_ path: String, _ fields: [(String, String)]) async throws -> APIAnswer {
        // A form is written as a query is.
        let query = APIRequest.get("", query: fields + [("client_id", oauthClientID)]).target
        return try await send(
            APIRequest(
                method: "POST", path: path,
                body: .data(
                    Data(query.dropFirst().utf8), contentType: "application/x-www-form-urlencoded")),
            timeout: 20)
    }
}
