import Foundation

/// How Purser is reached, read from the deployment when Purser starts (`GET /config/network`).
/// Nothing here can be changed from an app.
///
/// The web also checks the address its own page is open at. This app is not a browser at that
/// address, so `notes` and `warnings` leave those sentences out; `advice`, for the Security pane,
/// says what holds for an app too.
public struct NetworkReach: Hashable, Sendable, Decodable {
    let reach: String
    public let publicURL: String
    /// Where agents connect.
    public let agentURL: String
    let allowedHosts: [String]
    let bindAddress: String?
    let publicURLIsLocal: Bool
    let portReach: String
    let trustsEveryone: Bool
    let forwardedAllowIPs: String?
    /// The address this app came in at, and whether agents may use it too.
    let requestHost: String
    let isRequestHostAccepted: Bool
    let isViaProxy: Bool
    /// Nil when the proxy forwards no address.
    let isForwardedTrusted: Bool?
    let proxyAddress: String?
    /// The documentation about reaching Purser, and about a reverse proxy.
    public let guide: URL?
    public let proxyGuide: URL?

    /// The server's own documentation, at the address agents use.
    public var documents: [(title: String, address: URL)] {
        guard agentURL.hasSuffix("/mcp"), let base = Self.link(String(agentURL.dropLast(4)))
        else { return [] }
        return [
            ("API reference (Swagger)", base.appending(path: "docs")),
            ("ReDoc", base.appending(path: "redoc")),
            ("llms.txt (agent guide)", base.appending(path: "llms.txt")),
        ]
    }

    private enum CodingKeys: String, CodingKey {
        case reach
        case publicURL = "public_url"
        case agentURL = "mcp_url"
        case allowedHosts = "allowed_hosts"
        case bindAddress = "bind_address"
        case publicURLIsLocal = "public_url_is_local"
        case portReach = "port_reach"
        case trustsEveryone = "forwarded_trusts_everyone"
        case forwardedAllowIPs = "forwarded_allow_ips"
        case requestHost = "request_host"
        case isRequestHostAccepted = "request_host_accepted"
        case isViaProxy = "via_proxy"
        case isForwardedTrusted = "forwarded_trusted"
        case proxyAddress = "proxy_address"
        case guide = "guide_url"
        case proxyGuide = "proxy_guide_url"
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        reach = try values.decode(String.self, forKey: .reach)
        publicURL = try values.decode(String.self, forKey: .publicURL)
        agentURL = try values.decode(String.self, forKey: .agentURL)
        allowedHosts = try values.decode([String].self, forKey: .allowedHosts)
        bindAddress = try values.decodeIfPresent(String.self, forKey: .bindAddress)
        publicURLIsLocal = try values.decode(Bool.self, forKey: .publicURLIsLocal)
        portReach = try values.decode(String.self, forKey: .portReach)
        trustsEveryone = try values.decode(Bool.self, forKey: .trustsEveryone)
        forwardedAllowIPs = try values.decodeIfPresent(String.self, forKey: .forwardedAllowIPs)
        requestHost = try values.decode(String.self, forKey: .requestHost)
        isRequestHostAccepted = try values.decode(Bool.self, forKey: .isRequestHostAccepted)
        isViaProxy = try values.decode(Bool.self, forKey: .isViaProxy)
        isForwardedTrusted = try values.decodeIfPresent(Bool.self, forKey: .isForwardedTrusted)
        proxyAddress = try values.decodeIfPresent(String.self, forKey: .proxyAddress)
        guide = Self.link(try values.decode(String.self, forKey: .guide))
        proxyGuide = Self.link(try values.decode(String.self, forKey: .proxyGuide))
    }

    /// Only a web page: the server names it, and the browser opens it.
    private static func link(_ text: String) -> URL? {
        URL(string: text).flatMap {
            ["https", "http"].contains($0.scheme) && $0.host != nil ? $0 : nil
        }
    }

    /// Who can reach it.
    public var mode: String {
        switch reach {
        case "this_machine": "Reachable from: this machine only."
        case "home_network": "Reachable from: your home network at \(publicURL)."
        case "reverse_proxy":
            "Reachable through: a reverse proxy at \(publicURL). Purser serves plain HTTP behind "
                + "it; the proxy decides who can reach that address."
        default:
            "Reachable from: not reported. This deployment does not tell Purser how its port is "
                + "published (Docker Compose passes PURSER_BIND_ADDRESS), so this page does not "
                + "guess."
        }
    }

    /// What else there is to know about it.
    public var notes: [String] {
        var notes: [String] = []
        if reach == "home_network" {
            notes.append(
                "The admin password and agent tokens travel unencrypted (plain HTTP) on the home "
                    + "network, so keep it to a network you trust.")
        }
        if !allowedHosts.isEmpty {
            notes.append(
                "Also accepted by name: \(allowedHosts.joined(separator: ", ")) "
                    + "(PURSER_ALLOWED_HOSTS).")
        }
        if reach == "reverse_proxy", portReach == "this_machine" {
            notes.append(
                "Purser's own port is published on this machine only: everything else comes "
                    + "through the proxy.")
        }
        return notes
    }

    /// What stops an agent from connecting.
    public var agentWarnings: [String] {
        if reach == "home_network", publicURLIsLocal {
            return [
                "PURSER_PUBLIC_URL still says \(publicURL): agents on other machines are refused "
                    + "until it is this machine's address (or they use a name in "
                    + "PURSER_ALLOWED_HOSTS)."
            ]
        }
        if reach == "this_machine", !publicURLIsLocal {
            return [
                "PURSER_PUBLIC_URL is \(publicURL), but Purser's port is published on this "
                    + "machine only: other machines reach that address only through a proxy or "
                    + "tunnel you run on this machine."
            ]
        }
        return []
    }

    /// All that is wrong with how it is set up.
    public var warnings: [String] {
        agentWarnings + deploymentWarnings
    }

    /// What is wrong beside the addresses.
    var deploymentWarnings: [String] {
        var warnings: [String] = []
        if trustsEveryone {
            warnings.append(
                "FORWARDED_ALLOW_IPS=\(forwardedAllowIPs ?? "") trusts forwarded headers from "
                    + "every address, so any client can choose the address that the limit on "
                    + "failed sign-ins and wrong setup codes counts and the audit log records. "
                    + "List only the reverse proxy's address.")
        }
        if reach == "reverse_proxy", portReach == "home_network" {
            warnings.append(
                "Purser's own port is also published on the home network "
                    + "(PURSER_BIND_ADDRESS=\(bindAddress ?? "")), so machines there can reach "
                    + "Purser over plain HTTP without going through the proxy. Unless the proxy "
                    + "runs on another machine, set PURSER_BIND_ADDRESS=127.0.0.1 in .env, then "
                    + "run docker compose up -d.")
        }
        return warnings
    }
}
