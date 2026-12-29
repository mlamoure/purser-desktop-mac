import Foundation
import Observation
import PurserKit

/// What the Connect window shows for the step `ConnectFlow` is at.
///
/// While a server is being contacted, and under the sheet that asks about it, the page the person
/// was on stays.
@MainActor @Observable final class ConnectModel {
    enum Page: Equatable {
        case link
        case signIn
        case waiting(URL)
        case resuming
        case offline(String)
        case identityChanged(pinned: String, presented: String?)
        /// Signed in, but only until the app quits.
        case memoryOnly
        /// This app or the server needs an update.
        case version(VersionProblem)
        /// The server is new: its first administrator is created here.
        case administrator
        /// Signed in, and whether there is a setup to finish is being found out, or cannot be.
        case findingSetup(problem: String?)
        /// The steps after the sign-in.
        case steps
    }

    let connect: ConnectFlow
    /// Nil where only the connection is looked at.
    let setup: SetupModel?
    /// What the person typed or pasted, or the link that was opened.
    var link = ""
    /// The person asked for the link page, though there is a server.
    private(set) var choosesServer = false
    /// Whether the server does not know that this Mac signed out.
    private(set) var isStillListed = false

    /// Counts the times that the keyboard has to go into the window again: a question was answered,
    /// and while its sheet still closed it could not, or the window was closed and is back.
    private(set) var returns = 0

    private var stepPage = Page.link
    private var stepProblem: ConnectProblem?
    private var version: VersionProblem?
    private(set) var isChecking = false
    /// The server being contacted.
    private var contacted: String?
    /// The person signed in here, so a sign-in that is not stored is said here.
    @ObservationIgnored private var tellsAboutKeychain = false
    @ObservationIgnored private var last: ConnectStep?

    init(_ connect: ConnectFlow, setup: SetupModel? = nil) {
        self.connect = connect
        self.setup = setup
        update()
    }

    // MARK: What is shown

    var page: Page {
        if choosesServer { return .link }
        if let version { return .version(version) }
        guard let setup else { return stepPage }
        if stepPage == .signIn, setup.server == .new { return .administrator }
        if connect.step == .signedIn, stepPage != .memoryOnly, setup.holdsWindows {
            return setup.step == nil ? .findingSetup(problem: setup.problem?.sentence) : .steps
        }
        return stepPage
    }

    /// The steps of the setup stand at the left.
    var showsSteps: Bool { setup?.isSettingUp == true && page != .link }

    var server: String { connect.server?.hostLine ?? "" }

    /// The server has Purser's own certificate, which this app knows by its fingerprint and the
    /// browser does not know at all. The person signs in in the browser.
    var isUnknownToBrowser: Bool { connect.server?.fingerprintGroups != nil }

    /// The server that `version` is about, which may not be paired yet.
    var versionServer: String { stepPage == .link ? contacted ?? server : server }

    /// What is wrong, a sentence each. The last link that was opened may add its own.
    var problems: [String] { found.map(\.sentence) }

    private var found: [ConnectProblem] {
        let own = choosesServer || version != nil ? nil : stepProblem
        return [own, connect.linkProblem].compactMap(\.self)
    }

    var progress: String? { isChecking ? ConnectWords.contacting(contacted) : nil }

    /// Whether Escape and Cancel have something to go back to.
    var canGoBack: Bool {
        if isChecking || choosesServer { return true }
        if version != nil { return stepPage == .link || stepPage == .signIn }
        return switch stepPage {
        case .waiting, .resuming: true
        default: false
        }
    }

    // MARK: Following the flow

    /// Takes over the step the flow is at.
    func update() {
        let step = connect.step
        if step != last { take(step) }
        // This can be known a moment after the sign-in.
        if step == .signedIn, connect.tokenIsMemoryOnly, tellsAboutKeychain {
            tellsAboutKeychain = false
            stepPage = .memoryOnly
        }
    }

    private func take(_ step: ConnectStep) {
        last = step
        isChecking = step == .checking
        if case .signIn = step {} else { isStillListed = false }
        // Its page stays while it is tried again.
        if !isChecking { version = nil }
        switch step {
        // The page under it stays. A finished sign-in has none of its own.
        case .checking, .confirm:
            if stepPage == .memoryOnly { stepPage = .link }
            stepProblem = nil
        case .link(let problem): (stepPage, stepProblem, choosesServer) = (.link, problem, false)
        case .signIn(let problem): (stepPage, stepProblem) = (.signIn, problem)
        case .waiting(let url): (stepPage, stepProblem) = (.waiting(url), nil)
        case .resuming: (stepPage, stepProblem) = (.resuming, nil)
        case .offline(let problem): (stepPage, stepProblem) = (.offline(problem.sentence), nil)
        case .identityChanged(let pinned, let presented):
            (stepPage, stepProblem) = (.identityChanged(pinned: pinned, presented: presented), nil)
        case .signedIn: (stepPage, stepProblem) = (.link, nil)
        }
        switch step {
        case .link(.version(let problem)?), .signIn(.version(let problem)?),
            .offline(.version(let problem)):
            version = problem
        default: break
        }
    }

    // MARK: What the person does

    func submitLink() { open(link) }

    func windowIsBack() { returns += 1 }

    /// The person is back in the app. macOS says "refused" while its question about the local
    /// network is still open, and access is also given in System Settings, so the answer is found
    /// out by trying again.
    func cameBack() {
        guard page == .link, !isChecking, !link.isEmpty,
            found.contains(where: { if case .localNetworkDenied = $0 { true } else { false } })
        else { return }
        submitLink()
    }

    func open(_ text: String) {
        link = text
        contacted = (try? ConnectLink(parsing: text))?.hostLine
        connect.open(text)
        update()
    }

    /// `displayed` is the server the sheet shows.
    func trust(_ displayed: ConnectLink) {
        connect.trustServer(displayed)
        choosesServer = false
        link = ""
        update()
    }

    func signIn() {
        contacted = server
        tellsAboutKeychain = true
        connect.signIn()
        update()
    }

    /// The administrator was created, and signs in next. The browser opens by itself only where it
    /// can tell the server from another one: otherwise the person reads first what to look out for.
    func administratorCreated() {
        if isUnknownToBrowser { update() } else { signIn() }
    }

    /// Nothing is forgotten until the person trusts another server.
    func chooseServer() {
        link = ""
        choosesServer = true
    }

    func rePair() {
        link = ""
        connect.rePair()
        update()
    }

    /// After a version problem what was tried is done again, wherever that was.
    func tryAgain() {
        if case .findingSetup = page {
            setup?.tryAgain()
            return
        }
        switch stepPage {
        case .link where version != nil: return open(link)
        case .signIn where version != nil: return signIn()
        default: connect.tryAgain()
        }
        update()
    }

    /// The sentence about the Keychain was read. Returns whether the setup goes on.
    func goesOnToSetup() -> Bool {
        guard stepPage == .memoryOnly, setup?.holdsWindows == true else { return false }
        stepPage = .link
        return true
    }

    func goBack() {
        guard canGoBack else { return }
        if !isChecking, choosesServer {
            choosesServer = false
        } else {
            connect.cancel()
        }
        update()
    }

    /// The window closed: what it said has been read, and the next time it starts at the step.
    func windowClosed() {
        if stepPage == .memoryOnly { stepPage = .link }
        choosesServer = false
    }

    /// The sheet was answered with Cancel, so nothing is trusted.
    func declineServer() {
        connect.cancel()
        update()
    }

    func signedOutButStillListed() {
        guard case .signIn = connect.step else { return }
        isStillListed = true
    }
}
