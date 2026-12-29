import Foundation

/// What the Security pane says about how Purser is reached: what `notes` and `warnings` say, what
/// could be checked from here, and the lines that put a problem right.
extension NetworkReach {
    /// One thing to know about how it is reached.
    public struct Advice: Hashable, Sendable {
        public let sentence: String
        /// Lines to copy into a file on the server.
        public var lines: String?
        public var isWarning = false
    }

    /// `origin` is `AppSession.trustedOrigin`. `check` is what Purser's public address said about
    /// the proxy, nil while it is asked.
    public func advice(from origin: String? = nil, check: ProxyCheck? = nil) -> [Advice] {
        let untold = untold(at: origin)
        let agents = untold.isEmpty ? agentWarnings.map(warning) + mismatch : untold
        return notes.map { Advice(sentence: $0) } + agents + deploymentWarnings.map(warning)
            + proxyChecks(check) + forwardedFix
    }

    /// This app came through a proxy, at an address that Purser was not told is its own. It takes
    /// the place of the other warnings about addresses. With Purser's own certificate the app is
    /// connected to Purser itself, and `origin` is nil.
    public func untold(at origin: String?) -> [Advice] {
        guard reach != "reverse_proxy", isViaProxy, let origin,
            origin != (try? ServerAddress(publicURL))?.origin
        else { return [] }
        let refused =
            isRequestHostAccepted ? "" : ", agents that connect at \(origin)/mcp are refused"
        return [
            warning(
                "This app reaches Purser through a reverse proxy, at \(origin), but Purser has "
                    + "not been told that this is its address. Until it is, links and connection "
                    + "steps still say \(publicURL)\(refused) and the sign-in cookie is not "
                    + "limited to HTTPS."),
            Advice(
                sentence:
                    "To finish, set this line in the .env file next to docker-compose.yml, on the "
                    + "machine Purser runs on, then run docker compose up -d:",
                lines: "PURSER_PUBLIC_URL=\(origin)"),
        ]
    }

    /// A proxy is configured, and this app does not come through it.
    var needsProxyCheck: Bool { reach == "reverse_proxy" && !isViaProxy }

    /// This app came in at an address that agents are refused at.
    private var mismatch: [Advice] {
        if isRequestHostAccepted { return [] }
        let names = allowedHosts.map { ", \($0)" }.joined()
        return [
            warning(
                "This app reached Purser at \(requestHost), an address agents cannot use: Purser "
                    + "answers agents only at \(publicURL)\(names) and localhost on its own "
                    + "machine. Give agents \(agentURL), or add \(Self.host(of: requestHost)) "
                    + "to PURSER_ALLOWED_HOSTS in .env and run docker compose up -d.")
        ]
    }

    /// With a proxy configured: whether Purser trusts it. Where this app does not come through the
    /// proxy itself, Purser's public address was asked.
    private func proxyChecks(_ check: ProxyCheck?) -> [Advice] {
        guard reach == "reverse_proxy" else { return [] }
        var advice: [Advice] = []
        if !isViaProxy {
            advice += checked(check)
        } else if isForwardedTrusted == true {
            advice.append(
                Advice(
                    sentence: "Purser trusts this proxy's forwarded headers: it sees each "
                        + "visitor's own address."))
        } else if isForwardedTrusted == nil {
            advice.append(
                Advice(
                    sentence: "This proxy sends no X-Forwarded-For header, so Purser cannot tell "
                        + "visitors apart: the limit on failed sign-ins counts everyone together. "
                        + "See the reverse proxy guide."))
        }
        return advice
    }

    private func checked(_ check: ProxyCheck?) -> [Advice] {
        switch check {
        case nil:
            [
                Advice(
                    sentence: "Asking at \(publicURL) whether Purser trusts the proxy's forwarded "
                        + "headers…")
            ]
        case .trusted:
            [Advice(sentence: "Purser trusts the forwarded headers of the proxy at \(publicURL).")]
        case .notApplied:
            [
                warning(
                    "Purser does not apply the forwarded headers of the proxy at \(publicURL), so "
                        + "every visitor looks like the proxy: the limit on failed sign-ins counts "
                        + "everyone together, and the audit log records the proxy's address "
                        + "instead of the visitor's. "
                        + (forwardedAllowIPs.map {
                            "FORWARDED_ALLOW_IPS is \($0): either it does not include the address "
                                + "this proxy connects from, or the proxy sends no "
                                + "X-Forwarded-Proto header."
                        }
                            ?? "FORWARDED_ALLOW_IPS is not set, and Purser trusts no proxy until "
                            + "it names one.")),
                Advice(
                    sentence: "Set FORWARDED_ALLOW_IPS to the address the proxy connects from. See "
                        + "the reverse proxy guide."),
            ]
        case .otherAddress(let address):
            [
                warning(
                    "The proxy at \(publicURL) does not pass that address on: Purser is told it "
                        + "was reached at \(address). See the reverse proxy guide.")
            ]
        case .failed(let reason):
            [
                warning(
                    "The proxy at \(publicURL) could not be checked from this Mac: \(reason).")
            ]
        }
    }

    /// Purser sees the proxy as every visitor: the address it connected from is the one to name.
    private var forwardedFix: [Advice] {
        guard isViaProxy, isForwardedTrusted == false, let proxyAddress else { return [] }
        let why =
            forwardedAllowIPs.map {
                "FORWARDED_ALLOW_IPS is \($0), which does not include the address this proxy "
                    + "connects from."
            } ?? "FORWARDED_ALLOW_IPS is not set, and Purser trusts no proxy until it names one."
        let problem = warning(
            "Purser does not apply this proxy's forwarded headers, so every visitor looks like "
                + "the proxy (\(proxyAddress)): the limit on failed sign-ins counts everyone "
                + "together, and the audit log records the proxy's address instead of the "
                + "visitor's. \(why)")
        // A proxy beside a server that runs without Docker.
        if proxyAddress == "::1" || proxyAddress.hasPrefix("127.") {
            return [
                problem,
                Advice(
                    sentence:
                        "The proxy runs on the same machine as Purser. Earlier versions of Purser "
                        + "trusted a proxy there without being told; this one does not. Set this "
                        + "variable in the environment purser serve starts with, then restart "
                        + "Purser:", lines: "FORWARDED_ALLOW_IPS=\(proxyAddress)"),
                Advice(
                    sentence:
                        "Any program on this machine can then claim to be any visitor, so only do "
                        + "this where you trust the programs that run on it. See the reverse "
                        + "proxy guide."),
            ]
        }
        return [
            problem,
            Advice(
                sentence:
                    "Name the proxy's address in docker-compose.override.yml, then run docker "
                    + "compose up -d:",
                lines: [
                    "services:", "  purser:", "    environment:",
                    "      FORWARDED_ALLOW_IPS: \(proxyAddress)",
                ].joined(separator: "\n")),
            Advice(
                sentence:
                    "Docker may give the proxy another address when the network is recreated; "
                    + "the reverse proxy guide shows how to pin it."),
        ]
    }

    private func warning(_ sentence: String) -> Advice {
        Advice(sentence: sentence, isWarning: true)
    }

    /// A host without its port; an IPv6 address keeps its brackets.
    static func host(of address: String) -> String {
        if address.hasPrefix("["), let end = address.firstIndex(of: "]") {
            return String(address[...end])
        }
        return address.split(separator: ":").first.map(String.init) ?? address
    }
}
