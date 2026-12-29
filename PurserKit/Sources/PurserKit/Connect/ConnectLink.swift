import CryptoKit
import Foundation

/// How a server's certificate is trusted.
enum ServerTrust: Hashable, Sendable {
    /// Purser's own certificate authority, and no other.
    case pinned(Fingerprint)
    /// The authorities the Mac trusts.
    case system
}

/// The SHA-256 of a certificate.
struct Fingerprint: Hashable, Sendable {
    /// 64 lowercase hex digits.
    let hex: String

    init(of certificate: Data) {
        hex = SHA256.hash(data: certificate).map { byte in
            let digits = String(byte, radix: 16)
            return digits.count == 1 ? "0" + digits : digits
        }.joined()
    }

    /// `sha256:` and 64 hex digits, as the server prints it. Colons between bytes are fine.
    init?(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard text.hasPrefix("sha256:") else { return nil }
        let digits = text.dropFirst("sha256:".count).filter { $0 != ":" }
        guard digits.count == 64, digits.allSatisfy({ "0123456789abcdef".contains($0) }) else {
            return nil
        }
        hex = digits
    }

    /// In groups of four, to compare by eye or by ear.
    var groups: String {
        stride(from: 0, to: hex.count, by: 4).map { start in
            String(hex.dropFirst(start).prefix(4))
        }.joined(separator: " ")
    }
}

/// Why what the person pasted is not a server to connect to.
enum LinkProblem: Error, Equatable {
    case empty, notAConnectLink, noServer, plainHTTP, damagedFingerprint
}

/// A server to connect to: a `purser://connect` link from the web app, or an address.
///
///     purser://connect?url=https://host:8443&fp=sha256:<hex>     Purser's own authority, pinned
///     purser://connect?url=https://host&trust=system             the authorities the Mac trusts
///     https://host   or   host:8443                              the same
public struct ConnectLink: Equatable, Sendable {
    let server: ServerAddress
    let trust: ServerTrust

    init(server: ServerAddress, trust: ServerTrust) {
        self.server = server
        self.trust = trust
    }

    public init(parsing input: String) throws {
        let input = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if input.isEmpty { throw LinkProblem.empty }
        guard Self.isLink(input) else {
            // Only a link carries a fingerprint, so an address uses the Mac's own trust.
            server = try ServerAddress(input.contains("://") ? input : "https://\(input)")
            trust = .system
            return
        }
        guard let link = URLComponents(string: input), link.host?.lowercased() == "connect" else {
            throw LinkProblem.notAConnectLink
        }
        func value(_ name: String) -> String? {
            link.queryItems?.last { $0.name == name }?.value
        }
        guard let address = value("url") else { throw LinkProblem.noServer }
        server = try ServerAddress(address)
        if link.queryItems?.contains(where: { $0.name == "fp" }) == true {
            guard let fingerprint = Fingerprint(value("fp") ?? "") else {
                throw LinkProblem.damagedFingerprint
            }
            trust = .pinned(fingerprint)
        } else {
            trust = .system
        }
    }

    /// Whether this is written as a link, which any web page can open, and not as an address.
    static func isLink(_ input: String) -> Bool {
        input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("purser://")
    }

    /// `host`, or `host:port` when the port is not 443.
    public var hostLine: String { server.hostLine }

    /// The fingerprint of the server's own certificate authority, in groups of four. Nil when the
    /// server's certificate is checked against the authorities the Mac trusts.
    public var fingerprintGroups: String? { pin?.groups }

    var pin: Fingerprint? {
        if case .pinned(let fingerprint) = trust { fingerprint } else { nil }
    }
}
