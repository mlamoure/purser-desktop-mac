import Foundation
import Observation

/// The Security pane: sign-on, the encryption key, how long a sign-in lasts and how Purser is
/// reached. The pane says when it is looked at; nothing is read while it is not.
@MainActor @Observable public final class SecurityModel {
    /// Nil until they are read.
    public private(set) var settings: SecuritySettings?
    public private(set) var problem: ErrorWords?
    public private(set) var reach: NetworkReach?
    public private(set) var reachProblem: ErrorWords?
    /// What Purser's public address says about the proxy in front of it. Nil until it is asked.
    public private(set) var proxyCheck: ProxyCheck?

    @ObservationIgnored private unowned let session: AppSession
    @ObservationIgnored private var watches: [Watch] = []

    @ObservationIgnored private let askProxy: @Sendable (String) async throws -> ProxyCheck
    @ObservationIgnored private var checking: Task<Void, Never>?
    /// The public address that was asked since the pane came up.
    @ObservationIgnored private var asked: String?

    public convenience init(session: AppSession) {
        // Synthetic data makes no connection.
        let isSynthetic = session.synthetic != nil
        self.init(session: session) { isSynthetic ? .trusted : try await ProxyCheck.ask($0) }
    }

    /// For tests: what the public address says.
    init(session: AppSession, askProxy: @escaping @Sendable (String) async throws -> ProxyCheck) {
        self.session = session
        self.askProxy = askProxy
    }

    isolated deinit { checking?.cancel() }

    public func start() {
        guard watches.isEmpty, let reads = session.reads else { return }
        watches = [
            reads.watch(.get("/config"), as: SecuritySettings.self) { [weak self] in
                switch $0 {
                case .success(let settings):
                    self?.settings = settings
                    self?.problem = nil
                case .failure(let error): self?.problem = ErrorWords(error)
                }
            },
            reads.watch(.get("/config/network"), as: NetworkReach.self) { [weak self] in
                switch $0 {
                case .success(let reach):
                    self?.reach = reach
                    self?.reachProblem = nil
                    self?.checkProxy(reach)
                case .failure(let error): self?.reachProblem = ErrorWords(error)
                }
            },
        ]
    }

    public func stop() {
        watches = []
        checking?.cancel()
        checking = nil
        asked = nil
    }

    /// The advice of the pane, nil until it is read.
    public var advice: [NetworkReach.Advice]? {
        reach?.advice(from: session.trustedOrigin, check: proxyCheck)
    }

    /// Once each time the pane comes up. A read that comes again does not ask again.
    private func checkProxy(_ reach: NetworkReach) {
        guard reach.needsProxyCheck, asked != reach.publicURL else { return }
        asked = reach.publicURL
        proxyCheck = nil
        checking?.cancel()
        checking = Task { [weak self, askProxy] in
            guard let result = try? await askProxy(reach.publicURL), !Task.isCancelled else {
                return
            }
            self?.proxyCheck = result
        }
    }

    // MARK: This app's own connection

    /// The server this app connects to, and what vouches for it. Nil without a server.
    public var connection: (address: String, trust: String)? {
        guard let server = session.connect.server else { return nil }
        let trust =
            server.fingerprintGroups.map {
                "Purser's own certificate authority, fingerprint \($0)"
            } ?? "This Mac's trusted certificate authorities"
        return ("https://\(server.hostLine)", trust)
    }

    // MARK: Changing

    public func save(_ draft: SignOnDraft) async throws {
        guard let changes = draft.changes else { return }
        try await put(changes) { .write($0, hiding: [draft.sentSecret]) }
    }

    /// What to ask before a limit as it was typed is sent.
    public func question(_ limit: SessionLimit, typed: String) -> SettingsQuestion? {
        guard let old = settings?[limit], let new = limit.value(typed) else { return nil }
        return limit.question(from: old, to: new)
    }

    /// Sends a limit as it was typed. One the server would not take is refused here.
    public func set(_ limit: SessionLimit, typed: String) async throws {
        guard let value = limit.value(typed) else { throw SettingsProblem(limit.problem) }
        guard value != settings?[limit] else { return }
        try await put([limit.rawValue: .number(Decimal(value))]) { .setting($0) }
    }

    private func put(
        _ body: JSONValue, problem: (any Error) -> SettingsProblem
    ) async throws {
        do {
            let answer = try await client().write(.json("PUT", "/config", body))
            settings = try answer.decode(SecuritySettings.self)
            session.reads?.refresh("/config")
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw problem(error)
        }
    }

    // MARK: The key

    /// The key, for the sheet that shows it. Nil when someone confirmed meanwhile that they stored
    /// it: the server then never shows it again.
    public func readKey() async throws -> EncryptionKey? {
        struct Answer: Decodable {
            let key: String
            let fingerprint: String
        }
        do {
            let answer = try await client().get(.get("/auth/encryption-key"), as: Answer.self)
            return EncryptionKey(value: answer.key, fingerprint: answer.fingerprint)
        } catch PurserError.refused(status: 410, _, _, _, _) {
            session.reads?.refresh("/config")
            return nil
        }
    }

    public func confirmKeyStored() async throws {
        try await client().write(.json("POST", "/auth/encryption-key/ack", [:]))
        session.reads?.refresh("/config")
    }

    private func client() throws -> PurserClient {
        guard let client = session.client else { throw PurserError.signedOut("") }
        return client
    }
}
