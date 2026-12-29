import Foundation
import Testing

@testable import PurserKit

@Suite struct ReachAdviceTests {
    private func reach(_ changes: [String: JSONValue]) throws -> NetworkReach {
        let network = try Coding.decoder.decode(
            JSONValue.self, from: SyntheticBackend.fixture("Settings/network"))
        let base: [String: JSONValue] = [
            "public_url": "https://purser.example.com", "public_url_is_local": false,
            "mcp_url": "https://purser.example.com/mcp",
        ]
        return try Coding.decoder.decode(
            NetworkReach.self, from: Coding.encoder.encode(network.with(base).with(changes)))
    }

    // Linux: server_security.rs, a_proxy_that_is_not_trusted_gets_its_lines_to_copy.
    @Test func aProxyThatIsNotTrustedGetsItsLinesToCopy() throws {
        let proxy = try reach([
            "reach": "reverse_proxy", "port_reach": "this_machine", "via_proxy": true,
            "forwarded_trusted": false, "proxy_address": "172.18.0.5",
        ])
        #expect(proxy.mode.hasPrefix("Reachable through: a reverse proxy at https://purser"))
        let warning = proxy.advice().first { $0.isWarning }
        #expect(
            warning?.sentence.contains("every visitor looks like the proxy (172.18.0.5)") == true)
        #expect(warning?.sentence.hasSuffix("trusts no proxy until it names one.") == true)
        let lines = proxy.advice().compactMap(\.lines)
        #expect(
            lines == [
                "services:\n  purser:\n    environment:\n      FORWARDED_ALLOW_IPS: 172.18.0.5"
            ])
        let beside = try reach([
            "reach": "reverse_proxy", "via_proxy": true, "forwarded_trusted": false,
            "proxy_address": "127.0.0.1", "forwarded_allow_ips": "10.0.0.2",
        ])
        #expect(beside.advice().compactMap(\.lines) == ["FORWARDED_ALLOW_IPS=127.0.0.1"])
        #expect(beside.advice().contains { $0.sentence.contains("is 10.0.0.2, which does not") })
    }

    @Test func whatAProxyWasCheckedFor() throws {
        func words(_ changes: [String: JSONValue]) throws -> [String] {
            try reach(["reach": "reverse_proxy"].merging(changes) { $1 }).advice().map(\.sentence)
        }
        #expect(
            try words(["via_proxy": true, "forwarded_trusted": true])
                == [
                    "Purser trusts this proxy's forwarded headers: it sees each visitor's own "
                        + "address."
                ])
        #expect(try words(["via_proxy": true])[0].contains("sends no X-Forwarded-For header"))
        // This app does not come through the proxy, so the public address is asked.
        let direct = try reach(["reach": "reverse_proxy"])
        #expect(direct.needsProxyCheck)
        #expect(direct.advice()[0].sentence.hasPrefix("Asking at https://purser.example.com"))
        #expect(
            direct.advice(check: .trusted).map(\.sentence) == [
                "Purser trusts the forwarded headers of the proxy at https://purser.example.com."
            ])
        let refused = direct.advice(check: .notApplied)
        #expect(refused[0].isWarning && refused[0].sentence.hasSuffix("until it names one."))
        #expect(refused[1].sentence.hasPrefix("Set FORWARDED_ALLOW_IPS to the address"))
        let named = try reach(["reach": "reverse_proxy", "forwarded_allow_ips": "10.0.0.2"])
        #expect(named.advice(check: .notApplied)[0].sentence.contains("is 10.0.0.2: either"))
        let away = direct.advice(check: .failed("it took too long to answer"))
        #expect(away[0].sentence.hasSuffix("from this Mac: it took too long to answer."))
        for check in [
            nil, ProxyCheck.trusted, .notApplied, .otherAddress("a"), .failed(""),
        ] {
            #expect(!direct.advice(check: check).contains { $0.sentence.contains("browser") })
        }
        #expect(
            try words(["port_reach": "home_network", "bind_address": "0.0.0.0"])[0]
                .contains("(PURSER_BIND_ADDRESS=0.0.0.0)"))
    }

    // Web: Reachability.tsx, ProxyUntold.
    @Test func aProxyPurserWasNotToldAboutGetsTheLineToSet() throws {
        let origin = "https://ledger.example.com"
        let told: [String: JSONValue] = [
            "reach": "home_network", "public_url": "http://192.0.2.10:8000",
            "public_url_is_local": true, "via_proxy": true, "forwarded_trusted": true,
            "request_host": "ledger.example.com", "request_host_accepted": false,
        ]
        let untold = try reach(told)
        let advice = untold.advice(from: origin)
        #expect(advice.compactMap(\.lines) == ["PURSER_PUBLIC_URL=https://ledger.example.com"])
        let warnings = advice.filter(\.isWarning)
        // It takes the place of what the addresses would be warned of otherwise.
        #expect(warnings.count == 1)
        #expect(
            warnings[0].sentence.contains(
                "still say http://192.0.2.10:8000, agents that connect at "
                    + "https://ledger.example.com/mcp are refused and the sign-in cookie"))
        let accepted = try reach(told.merging(["request_host_accepted": true]) { $1 })
        #expect(accepted.untold(at: origin)[0].sentence.contains("say http://192.0.2.10:8000 and"))
        // With Purser's own certificate nothing stands between it and the app.
        #expect(untold.untold(at: nil).isEmpty && untold.advice().filter(\.isWarning).count == 2)
        for change: [String: JSONValue] in [
            ["public_url": "https://LEDGER.example.com/"], ["reach": "reverse_proxy"],
            ["via_proxy": false],
        ] {
            #expect(try reach(told.merging(change) { $1 }).untold(at: origin).isEmpty)
        }
    }

    @Test func theDeploymentsOwnProblems() throws {
        #expect(
            try reach(["reach": "this_machine", "public_url_is_local": true]).mode
                == "Reachable from: this machine only.")
        #expect(
            try reach(["reach": "this_machine"]).advice().map(\.sentence)[0].hasPrefix(
                "PURSER_PUBLIC_URL is https://purser.example.com, but Purser's port"))
        let local = try reach(["reach": "home_network", "public_url_is_local": true])
        #expect(
            local.advice().contains {
                $0.isWarning && $0.sentence.hasPrefix("PURSER_PUBLIC_URL still says")
            })
        #expect(try reach([:]).mode.contains("not reported"))
        let everyone = try reach([
            "forwarded_trusts_everyone": true, "forwarded_allow_ips": "*",
        ])
        #expect(everyone.advice()[0].sentence.hasPrefix("FORWARDED_ALLOW_IPS=* trusts"))
        let refused = try reach([
            "request_host_accepted": false, "request_host": "ledger.example.com:8443",
            "allowed_hosts": ["books.example.com"],
        ])
        #expect(
            refused.advice().last?.sentence.contains(
                "add ledger.example.com to PURSER_ALLOWED_HOSTS") == true)
        #expect(refused.advice()[0].sentence.hasPrefix("Also accepted by name: books.example.com"))
    }

    @Test func aHostWithoutItsPort() {
        #expect(NetworkReach.host(of: "[::1]:8443") == "[::1]")
        #expect(NetworkReach.host(of: "purser.example.com:8443") == "purser.example.com")
        #expect(
            SignOnSettings.redirectAddress("https://purser.example.com/")
                == "https://purser.example.com/auth/oidc/callback")
    }

    @Test func onlyAWebPageIsAGuide() throws {
        #expect(try reach(["guide_url": "file:///etc/hosts"]).guide == nil)
        #expect(try reach([:]).guide != nil)
    }
}
