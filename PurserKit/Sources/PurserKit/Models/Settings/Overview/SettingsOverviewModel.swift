import Foundation
import Observation

/// How each section of the settings stands now. It reads only what its rows say, and for a member
/// nothing that is an administrator's. A read that fails leaves its own row without a state.
@MainActor @Observable public final class SettingsOverviewModel {
    public let isAdministrator: Bool

    private var connections: [JSONValue]?
    private var inventory: [JSONValue]?
    private var categorizes: Bool?
    private var rules: [JSONValue]?
    private var prices: [JSONValue]?
    private var tokens: [JSONValue]?
    private var config: JSONValue?
    private var users: Int?
    /// The newest change, and nil in it when there is none.
    private var lastChange: Date??

    @ObservationIgnored private let server: SettingsServer
    @ObservationIgnored private var watches: [Watch] = []

    public convenience init?(session: AppSession) {
        guard let server = SettingsServer(session) else { return nil }
        self.init(server)
    }

    init(_ server: SettingsServer) {
        self.server = server
        isAdministrator = server.isAdministrator
        watch("/connections") { $0.connections = $1.elements }
        watches.append(
            server.watch("/connections/inventory") { [weak self] in
                // Also when it failed: the connections then stand without their banks.
                self?.inventory = (try? $0.get())?.elements ?? self?.inventory ?? []
            })
        watch("/categorize/status") { $0.categorizes = $1.flag("configured") }
        watch("/rules") { $0.rules = $1.elements }
        watch("/prices/status") { $0.prices = $1.list("symbols") }
        watch("/tokens", query: [("include_expired", "false")]) { model, answer in
            model.tokens = answer.elements.filter { $0.text("kind") == "api" }
        }
        if isAdministrator {
            watch(ServerConfig.path) { $0.config = $1 }
            watch("/users") { $0.users = $1.elements.count }
            watch("/audit", query: [("kind", "change"), ("limit", "1")]) {
                $0.lastChange = .some($1.list("items").first?.moment("at"))
            }
        }
    }

    public var values: Values { server.values }

    private func watch(
        _ path: String, query: [(String, String)] = [],
        take: @escaping @MainActor (SettingsOverviewModel, JSONValue) -> Void
    ) {
        watches.append(
            server.watch(path, query: query) { [weak self] in
                if let self, let answer = try? $0.get() { take(self, answer) }
            })
    }

    /// Nobody looks at the pane.
    public func pause() { for watch in watches { watch.pause() } }
    public func resume() { for watch in watches { watch.resume() } }

    // MARK: Words

    /// What stands under a section's name in place of what it is for.
    public func detail(of place: SettingsSection.ID, now: Date) -> String? {
        place == .connections ? banks(now)?.detail : nil
    }

    /// Nil until it is read, and for a section that has none.
    public func state(of place: SettingsSection.ID, now: Date) -> FeedState? {
        switch place {
        case .connections: banks(now)?.state
        case .categories, .categorization:
            categorizes.map { FeedState($0 ? "AI on" : "AI off", .quiet) }
        case .rules: rules.map(state(ofRules:))
        case .marketData: prices.map(state(ofPrices:))
        case .agents: tokens.map { state(ofTokens: $0, now: now) }
        case .general: ServerConfig(config ?? [:]).timeZone.map { FeedState($0, .quiet) }
        case .users: users.map { FeedState(values.count($0, "user", "users"), .quiet) }
        case .security: config.flatMap(state(ofSignIn:))
        case .audit:
            lastChange.map { change in
                FeedState(
                    change.map { "Last change \(values.relative($0, now: now))" }
                        ?? "No changes yet", .quiet)
            }
        case .devices, .account, .events, .askBefore, .integration, .reach: nil
        }
    }

    private func banks(_ now: Date) -> (detail: String?, state: FeedState)? {
        // One without the other would first say that all is well.
        guard let connections, let inventory else { return nil }
        return FeedConnection.overview(
            FeedConnection.list(connections, inventory: inventory, discovered: [:]),
            schedule: config.flatMap { ServerConfig($0).schedule }, values: values, now: now)
    }

    private func state(ofRules rules: [JSONValue]) -> FeedState {
        let drafts = rules.count { $0.text("state") == "draft" }
        let active = values.count(rules.count { $0.text("state") == "active" }, "rule", "rules")
        return FeedState(
            drafts == 0
                ? active : "\(active) · \(values.count(drafts, "draft", "drafts")) to review",
            .quiet)
    }

    private func state(ofPrices symbols: [JSONValue]) -> FeedState {
        let stale = symbols.count { $0.flag("stale") }
        if symbols.isEmpty { return FeedState("No symbols to price", .quiet) }
        if stale > 0 {
            let all = values.count(symbols.count, "price", "prices")
            return FeedState("\(stale.formatted()) of \(all) stale", .warning)
        }
        return FeedState(
            "\(values.count(symbols.count, "symbol", "symbols")), prices current", .good)
    }

    private func state(ofTokens tokens: [JSONValue], now: Date) -> FeedState {
        if tokens.isEmpty { return FeedState("No tokens yet", .quiet) }
        let used = tokens.compactMap { $0.moment("last_used_at") }.max()
            .map { "last used \(values.relative($0, now: now))" }
        return FeedState(
            "\(values.count(tokens.count, "token", "tokens")) · \(used ?? "never used")", .quiet)
    }

    private func state(ofSignIn config: JSONValue) -> FeedState? {
        guard let settings = config["values"], let days = settings.number("session_ttl_days")
        else { return nil }
        let how =
            settings.flag("oidc_enabled") ? "Password and single sign-on" : "Password sign-in"
        return FeedState("\(how) · \(days)-day sessions", .quiet)
    }
}

extension ServerConfig {
    var timeZone: String? { values.text("timezone") }
}
