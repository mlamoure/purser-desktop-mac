import AppKit
import Synchronization
import Testing

@testable import PurserKit

/// What the Connect window shows for each step, with a stand-in for the server's answer.
@MainActor @Suite struct ConnectModelTests {
    private static let pin = String(repeating: "0123456789abcdef", count: 4)
    private static let first =
        "purser://connect?url=https://purser.example.com:8443&fp=sha256:\(pin)"
    private static let other = "purser://connect?url=https://other.example.com&trust=system"
    private static let away = "purser://connect?url=https://away.example.com&trust=system"

    private let store = MemoryStore()

    /// Whether macOS lets the app reach the local network.
    private final class Access: Sendable {
        let isAllowed = Mutex(false)
        let tries = Mutex(0)
    }
    private let access = Access()

    /// What the app opened in it.
    private final class Browser { var opened: [URL] = [] }

    private func withModel(
        signedInTo stored: String? = nil, browser: Browser = Browser(),
        _ work: (ConnectModel, ConnectFlow) async throws -> Void
    ) async throws {
        let preferences = MemoryDefaults()
        if let stored {
            let link = try ConnectLink(parsing: stored)
            Pairing(link: link, deviceName: "Test Mac").save(to: preferences)
        }
        let flow = ConnectFlow(
            store: store, openURL: { browser.opened.append($0) }, preferences: preferences,
            appVersion: "2027.1.0",
            discover: { [access] server, _ in
                if server.link.hostLine.hasPrefix("near") {
                    access.tries.withLock { $0 += 1 }
                    if !access.isAllowed.withLock({ $0 }) { throw PurserError.localNetworkDenied }
                }
                if server.link.hostLine.hasPrefix("away") {
                    throw PurserError.unreachable("no route")
                }
                return ServerMetadata(
                    authorize: "/oauth/authorize", token: "/oauth/token", revoke: "/oauth/revoke",
                    version: "2027.1.0")
            })
        try await work(ConnectModel(flow), flow)
    }

    private func wait(
        _ what: Comment, _ model: ConnectModel, until isTrue: () -> Bool
    ) async {
        let isSo = await happens {
            model.update()
            return isTrue()
        }
        #expect(isSo, what)
    }

    private func isAsking(_ flow: ConnectFlow) -> Bool {
        if case .confirm = flow.step { true } else { false }
    }

    @Test func aLinkIsCheckedAskedAboutAndThenSignedInTo() async throws {
        try await withModel { model, flow in
            #expect(model.page == .link && model.problems.isEmpty && !model.canGoBack)
            model.link = Self.first
            model.submitLink()
            #expect(model.isChecking && model.page == .link && model.canGoBack)
            #expect(model.progress == "Contacting purser.example.com:8443…")
            await wait("asks", model) { isAsking(flow) }
            // The page stays under the question.
            #expect(model.page == .link && !model.isChecking && flow.server == nil)
            model.trust(try ConnectLink(parsing: Self.first))
            #expect(model.page == .signIn && model.server == "purser.example.com:8443")
            #expect(model.link.isEmpty)
        }
    }

    @Test func decliningTrustsNothingAndKeepsWhatWasTyped() async throws {
        try await withModel { model, flow in
            model.open(Self.first)
            await wait("asks", model) { isAsking(flow) }
            model.declineServer()
            #expect(model.page == .link && model.link == Self.first && flow.server == nil)
        }
    }

    @Test func aLinkThatIsNoneSaysWhy() async throws {
        try await withModel { model, _ in
            model.link = "http://purser.example.com"
            model.submitLink()
            #expect(model.problems.count == 1)
            #expect(model.problems.first?.contains("never plain http://") == true)
        }
    }

    @Test func choosingAnotherServerForgetsNothingUntilItIsTrusted() async throws {
        try await withModel(signedInTo: Self.away) { model, flow in
            store.write("purser_rt_synthetic", server: "https://away.example.com")
            flow.resume()
            await wait("is offline", model) {
                if case .offline = model.page { true } else { false }
            }
            model.chooseServer()
            #expect(model.page == .link && model.canGoBack)
            model.goBack()
            #expect(model.page == .offline("away.example.com did not answer (no route)."))

            model.chooseServer()
            model.open(Self.other)
            await wait("asks", model) { isAsking(flow) }
            #expect(flow.server?.hostLine == "away.example.com")
            model.declineServer()
            await wait("is back", model) { !model.isChecking && flow.step != .resuming }
            #expect(flow.server?.hostLine == "away.example.com" && model.page == .link)

            model.open(Self.other)
            await wait("asks again", model) { isAsking(flow) }
            model.trust(try ConnectLink(parsing: Self.other))
            #expect(model.page == .signIn && model.server == "other.example.com")
        }
    }

    @Test func aFailedLinkSaysWhyOnThePageItWasTypedOn() async throws {
        try await withModel(signedInTo: Self.other) { model, flow in
            flow.resume()
            await wait("asks to sign in", model) { model.page == .signIn }
            model.chooseServer()
            model.open(Self.away)
            await wait("gives up", model) { !model.problems.isEmpty && !model.isChecking }
            #expect(model.page == .link && model.problems.count == 1)
            #expect(model.problems.first?.contains("away.example.com did not answer") == true)
            #expect(flow.server?.hostLine == "other.example.com")
        }
    }

    @Test func aDeviceThatStaysListedIsSaidOnTheSignInPageOnly() async throws {
        try await withModel(signedInTo: Self.other) { model, flow in
            flow.resume()
            await wait("asks to sign in", model) { model.page == .signIn }
            model.signedOutButStillListed()
            #expect(model.isStillListed)
            model.signIn()
            #expect(!model.isStillListed && model.isChecking && model.page == .signIn)
            await wait("waits for the browser", model) {
                if case .waiting = model.page { true } else { false }
            }
            model.goBack()
            #expect(model.page == .signIn && !model.isStillListed && model.problems.isEmpty)
        }
    }

    @Test func aRefusedLocalNetworkIsTriedAgainWhenThePersonComesBack() async throws {
        try await withModel { model, flow in
            model.cameBack()
            #expect(!model.isChecking, "nothing was refused")
            model.open("https://near.example.com")
            await wait("is refused", model) { !model.problems.isEmpty }
            #expect(
                model.problems.first?.contains(
                    "System Settings › \(ConnectWords.localNetworkSetting)") == true)
            let isRefusal =
                if case .link(problem: .localNetworkDenied?) = flow.step { true } else { false }
            #expect(isRefusal, "the step says so itself, whatever its words")
            model.cameBack()
            await wait("is refused again", model) { !model.isChecking }
            #expect(!model.problems.isEmpty && access.tries.withLock { $0 } == 2)
            access.isAllowed.withLock { $0 = true }
            model.cameBack()
            await wait("goes on", model) { model.page == .signIn }
            #expect(access.tries.withLock { $0 } == 3)
        }
    }

    /// After the first administrator is created, the sign-in is next. The browser opens by itself
    /// only at an address whose certificate it can check.
    @Test func theBrowserOpensByItselfOnlyWhereItKnowsTheCertificate() async throws {
        for (link, opensItself) in [(Self.first, false), (Self.other, true)] {
            let browser = Browser()
            try await withModel(signedInTo: link, browser: browser) { model, flow in
                flow.resume()
                await wait("asks to sign in", model) { model.page == .signIn }
                #expect(model.isUnknownToBrowser == !opensItself)
                model.administratorCreated()
                #expect(model.isChecking == opensItself)
                if !opensItself {
                    try await Task.sleep(for: .milliseconds(100))
                    model.update()
                    #expect(model.page == .signIn && browser.opened.isEmpty)
                    model.signIn()
                }
                await wait("waits for the browser", model) {
                    if case .waiting = model.page { true } else { false }
                }
                #expect(browser.opened.count == 1)
                model.goBack()
            }
        }
    }

    @Test func aFingerprintIsSpokenByGroup() {
        #expect(ConnectWords.spoken(fingerprint: "0123 abcd") == "0 1 2 3, a b c d")
    }
}
