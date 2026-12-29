import Foundation

/// A server's address: `https`, a host and a port, nothing else. The only way to make one is to
/// read an `https` address, so nothing that holds one can use plain HTTP.
struct ServerAddress: Hashable, Sendable {
    /// `https://host` or `https://host:port`: the OAuth issuer, and the key the sign-in is stored
    /// under.
    let origin: String
    /// As it stands in the address, so an IPv6 address has its brackets.
    let host: String
    let port: Int

    /// Path, query and fragment are dropped.
    init(_ text: String) throws(LinkProblem) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Foundation would otherwise repair what was typed into some other address.
        guard let url = URLComponents(string: text, encodingInvalidCharacters: false),
            let scheme = url.scheme?.lowercased()
        else { throw .noServer }
        switch scheme {
        case "https": break
        case "http": throw .plainHTTP
        default: throw .notAConnectLink
        }
        guard let host = url.encodedHost?.lowercased(), Self.isName(host),
            url.user == nil, url.password == nil, (1...65_535).contains(url.port ?? 443)
        else { throw .noServer }
        self.host = host
        port = url.port ?? 443
        origin = "https://\(host)" + (port == 443 ? "" : ":\(port)")
    }

    /// Whether a host can be one: a name of the characters names are made of, no longer than DNS
    /// allows, or an address. A sentence cannot pass for one.
    private static func isName(_ host: String) -> Bool {
        let isLiteral = host.hasPrefix("[") && host.hasSuffix("]")
        return (1...253).contains(host.utf8.count)
            && host.utf8.allSatisfy { byte in
                switch byte {
                case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"),
                    UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: "_"):
                    true
                case UInt8(ascii: ":"), UInt8(ascii: "["), UInt8(ascii: "]"): isLiteral
                default: false
                }
            }
    }

    /// `host`, or `host:port` when the port is not 443.
    var hostLine: String { port == 443 ? host : "\(host):\(port)" }

    /// The full address of a path and query on this server, `https` or `wss` only. Every connection
    /// starts here, and the system would not stop plain HTTP (DESIGN.md §3, item 9).
    func url(_ target: String, scheme: String = "https") throws -> URL {
        guard ["https", "wss"].contains(scheme), target.hasPrefix("/"),
            let url = URL(string: origin + target),
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            try ServerAddress(url.absoluteString) == self
        else { throw PurserError.unreadable("not a path on this server") }
        parts.scheme = scheme
        return parts.url ?? url
    }
}
