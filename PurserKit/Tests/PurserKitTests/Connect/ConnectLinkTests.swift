import Foundation
import Testing

@testable import PurserKit

private let hex = "0a884b91b463702c1ab29bbeb641c9896d9aa1a93bee2b60109919c4a5b90046"

@Suite struct ConnectLinkTests {
    @Test func aLinkWithAFingerprintPinsPursersAuthority() throws {
        let link = try ConnectLink(
            parsing: "purser://connect?url=https://purser.example.com:8443&fp=sha256:\(hex)")
        #expect(link.server.origin == "https://purser.example.com:8443")
        #expect(link.pin?.hex == hex)
        #expect(link.hostLine == "purser.example.com:8443")
        let groups = try #require(link.fingerprintGroups)
        #expect(groups.hasPrefix("0a88 4b91 b463 "))
        #expect(groups.split(separator: " ").allSatisfy { $0.count == 4 })
        #expect(groups.replacing(" ", with: "") == hex)
    }

    @Test func anEscapedLinkIsTheSameLink() throws {
        #expect(
            try ConnectLink(
                parsing: "purser://connect?url=https%3A%2F%2Fa.example.com%3A8443&fp=sha256:\(hex)")
                == ConnectLink(
                    parsing: "purser://connect?url=https://a.example.com:8443&fp=sha256:\(hex)"))
    }

    @Test func aLinkWithSystemTrustPinsNothing() throws {
        let link = try ConnectLink(
            parsing: "purser://connect?url=https://purser.example.com&trust=system")
        #expect(link.trust == .system)
        #expect(link.fingerprintGroups == nil)
        #expect(link.hostLine == "purser.example.com")
    }

    @Test func aFingerprintWinsOverSystemTrust() throws {
        let link = try ConnectLink(
            parsing: "purser://connect?url=https://a.example.com&trust=system&fp=sha256:\(hex)")
        #expect(link.pin?.hex == hex)
    }

    @Test(arguments: [
        "purser.example.com", "  https://purser.example.com/  ", "HTTPS://PURSER.example.com",
        "https://purser.example.com:443/settings?x=1#y",
    ])
    func anAddressIsReducedToItsOriginWithSystemTrust(input: String) throws {
        let link = try ConnectLink(parsing: input)
        #expect(link.server.origin == "https://purser.example.com")
        #expect(link.trust == .system)
    }

    @Test(arguments: [
        ("purser.example.com:8443", "https://purser.example.com:8443"),
        ("purser:8443", "https://purser:8443"), ("192.168.1.20:8443", "https://192.168.1.20:8443"),
        ("https://[::1]:8443/x", "https://[::1]:8443"),
    ])
    func aPortStays(input: String, origin: String) throws {
        #expect(try ConnectLink(parsing: input).server.origin == origin)
    }

    @Test(arguments: [
        "purser://connect?url=http://purser.example.com:8000", "http://purser.example.com:8000",
        "http://192.168.1.20:8000", "HTTP://purser.example.com", "http://localhost",
    ])
    func plainHTTPIsRefused(input: String) {
        #expect(throws: LinkProblem.plainHTTP) { try ConnectLink(parsing: input) }
        #expect(Words.problem(LinkProblem.plainHTTP, host: "").sentence.contains("HTTPS only"))
    }

    /// Nobody can sign in on the web of a new server, or of one that was reinstalled.
    @Test func everyWayToALinkNamesTheCommandToo() {
        let problems: [any Error] = [
            LinkProblem.plainHTTP, PurserError.untrusted("self-signed"),
            PurserError.identityChanged(pinned: "0123", presented: nil),
        ]
        for problem in problems {
            let said = Words.problem(problem, host: "purser.example.com", isNew: true).sentence
            #expect(said.contains("Connect a device"), "\(said)")
            #expect(said.contains("run “purser admin connect-link”"), "\(said)")
        }
    }

    @Test(arguments: [
        ("   ", LinkProblem.empty), ("ftp://purser.example.com", .notAConnectLink),
        ("purser://open?url=https://a.example.com", .notAConnectLink),
        ("purser://connect?fp=x", .noServer), ("https://user:pw@purser.example.com", .noServer),
        ("https://", .noServer), ("https://a.example.com:99999", .noServer),
        ("two words", .noServer),
        ("purser://connect?url=https://a.example.com&fp=sha256:abcd", .damagedFingerprint),
        ("purser://connect?url=https://a.example.com&fp=", .damagedFingerprint),
        ("purser://connect?url=https://a.example.com&fp", .damagedFingerprint),
        ("purser://connect?url=https://a.example.com&fp=\(hex)", .damagedFingerprint),
    ])
    func badInputIsRefused(input: String, problem: LinkProblem) {
        #expect(throws: problem) { try ConnectLink(parsing: input) }
    }

    /// A host is shown as the server's address, so it holds nothing but a name or an address.
    @Test func aHostIsANameOrAnAddress() throws {
        for host in [
            "sign,in(again)!.example.com", "a'b.example.com", String(repeating: "a.", count: 127),
        ] {
            #expect(throws: LinkProblem.noServer, "\(host)") {
                try ServerAddress("https://\(host)")
            }
        }
        for host in ["my_nas", "a-b.example.com", "xn--bcher-kva.example.com", "[fe80::1]"] {
            #expect(try ServerAddress("https://\(host)").host == host)
        }
    }

    @Test func aRequestStaysOnItsServerOverHTTPS() throws {
        let server = try ServerAddress("https://purser.example.com:8443")
        #expect(
            try server.url("/accounts?x=1").absoluteString
                == "https://purser.example.com:8443/accounts?x=1")
        #expect(try server.url("/live", scheme: "wss").scheme == "wss")
        for path in ["", "accounts", "@elsewhere.example.com/", ".elsewhere.example.com/", "1/x"] {
            #expect(throws: (any Error).self) { try server.url(path) }
        }
    }
}

@Suite struct PairingTests {
    @Test func aPairingRoundTripsAndKeepsNoSecret() throws {
        try withPreferences { preferences in
            #expect(Pairing.load(from: preferences) == nil)
            for text in [
                "purser://connect?url=https://a.example.com:8443&fp=sha256:\(hex)", "a.example.com",
            ] {
                let pairing = Pairing(link: try ConnectLink(parsing: text), deviceName: "desk 7")
                pairing.save(to: preferences)
                #expect(Pairing.load(from: preferences) == pairing)
            }
            Pairing.forget(in: preferences)
            #expect(Pairing.load(from: preferences) == nil)
        }
    }

    /// A program without access to this app's preferences can still start it with an argument, and
    /// can write what every app reads. Neither may choose the server.
    @Test func onlyWhatTheAppStoredItselfIsAPairing() throws {
        let theirs = [
            "PairedServer": [
                "address": "https://other.example.com", "trust": "pinned", "deviceName": "x",
                "fingerprint": "sha256:\(hex)",
            ]
        ]
        let preferences = UserDefaults.standard
        let arguments = preferences.volatileDomain(forName: UserDefaults.argumentDomain)
        func setArguments(_ values: [String: Any]) {
            preferences.removeVolatileDomain(forName: UserDefaults.argumentDomain)
            preferences.setVolatileDomain(values, forName: UserDefaults.argumentDomain)
        }
        setArguments(arguments.merging(theirs) { $1 })
        defer { setArguments(arguments) }
        try #require(preferences.dictionary(forKey: "PairedServer") != nil, "it is found there")
        #expect(Pairing.load(from: preferences) == nil)
    }

    @Test func aDamagedPairingNeverBecomesAWeakerOne() throws {
        try withPreferences { preferences in
            let good = [
                "address": "https://a.example.com", "trust": "pinned", "deviceName": "desk",
                "fingerprint": "sha256:\(hex)",
            ]
            for (key, value) in [
                ("fingerprint", nil), ("fingerprint", "sha256:12"), ("trust", "system"),
                ("trust", nil), ("address", "http://a.example.com"),
            ] {
                var damaged = good
                damaged[key] = value
                preferences.set(damaged, forKey: "PairedServer")
                #expect(Pairing.load(from: preferences) == nil, "\(key)")
            }
        }
    }

    @MainActor @Test func deviceNamesAreCleanedAsTheServerDoes() {
        #expect(DeviceName.clean("  my\tlaptop\n ") == "my laptop")
        #expect(DeviceName.clean(String(repeating: "x", count: 150)).count == 100)
        #expect(DeviceName.clean(" \n ") == "")
        #expect(!DeviceName.standard.isEmpty)
    }
}

/// Preferences of their own, gone afterwards.
func withPreferences<T>(_ work: (UserDefaults) throws -> T) throws -> T {
    try work(MemoryDefaults())
}
