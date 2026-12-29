import Foundation
import Observation

/// The Rules pane without a window.
@MainActor @Observable public final class RulesModel {
    public private(set) var rules: [Rule] = []
    public private(set) var hasRead = false
    public private(set) var failure: ErrorWords?
    /// The accounts a transfer rule can be between.
    public private(set) var accounts: [Account] = []
    public let canWrite: Bool

    public struct Account: Hashable, Sendable, Identifiable {
        public let id: String
        public let name: String
        public let currency: String
    }

    @ObservationIgnored private let server: SettingsServer
    @ObservationIgnored private var watches: [Watch] = []
    @ObservationIgnored private var answers: [JSONValue] = []
    @ObservationIgnored private var named: [(path: String, name: String)] = []
    @ObservationIgnored private var currencies = Currencies()
    @ObservationIgnored private var categories: [(path: String, name: String)] = []

    public convenience init?(session: AppSession) {
        guard let server = SettingsServer(session) else { return nil }
        self.init(server)
    }

    init(_ server: SettingsServer) {
        self.server = server
        canWrite = server.canWrite
        func pairs(_ answer: JSONValue) -> [(path: String, name: String)] {
            answer.elements.compactMap { one in
                one.text("path").map { ($0, one.text("name") ?? "") }
            }
        }
        watches = [
            server.watch("/rules") { [weak self] result in
                switch result {
                case .success(let answer):
                    self?.answers = answer.elements
                    self?.hasRead = true
                    self?.failure = nil
                    self?.rebuild()
                case .failure(let error): self?.failure = ErrorWords(error)
                }
            },
            server.watch(
                "/accounts", query: [("include_hidden", "true"), ("include_closed", "true")]
            ) { [weak self] in
                guard let self, let answer = try? $0.get() else { return }
                named = pairs(answer)
                currencies = Currencies()
                accounts = answer.elements.compactMap { account in
                    guard let id = account.text("id"), !account.flag("is_virtual") else {
                        return nil
                    }
                    let currency = account.text("currency") ?? Values.unknownCurrency
                    currencies.add(currency, for: [id, account.text("path")].compactMap(\.self))
                    return Account(
                        id: id, name: account.text("name") ?? "", currency: currency)
                }
                rebuild()
            },
            server.watch("/categories") { [weak self] in
                guard let self, let answer = try? $0.get() else { return }
                categories = pairs(answer)
                rebuild()
            },
        ]
    }

    public var values: Values { server.values }

    private func rebuild() {
        let names = PathNames(named + categories)
        let new = answers.compactMap {
            Rule($0, name: names.name, currencies: currencies, values: values)
        }
        if new != rules { rules = new }
    }

    /// The rules of a kind in the order they are tried, the deleted ones last.
    public func rules(_ kind: Rule.Kind, deleted: Bool = true) -> [Rule] {
        let all = rules.filter { $0.kind == kind }
        return all.filter { $0.state != .deleted }
            + (deleted ? all.filter { $0.state == .deleted } : [])
    }

    public func pause() {
        for watch in watches { watch.pause() }
    }
    public func resume() {
        for watch in watches { watch.resume() }
    }

    // MARK: Changing

    /// Sets a rule's state. A transfer rule that would link pairs at once is not activated: the
    /// answer says how many, and `confirming` sends that number back.
    public func set(
        _ rule: Rule, _ state: Rule.State, confirming count: Int? = nil
    ) async throws -> LinkConfirmation? {
        try await confirmed(count, activates: true, rule.kind == .transfers) { count in
            .json(
                "POST", "/rules/\(rule.id)/state",
                [
                    "state": .string(state.rawValue),
                    "confirm_links": count.map { .number(Decimal($0)) } ?? .null,
                ])
        }
    }

    public func save(
        _ form: TransferRuleForm, confirming count: Int? = nil
    ) async throws -> LinkConfirmation? {
        try await confirmed(count, activates: false, true, form.request)
    }

    private func confirmed(
        _ count: Int?, activates: Bool, _ mayLink: Bool, _ request: (Int?) -> APIRequest
    ) async throws -> LinkConfirmation? {
        do {
            try await server.write(request(count))
            return nil
        } catch let error as PurserError {
            guard mayLink, case .refused(_, _, let message, _, _) = error,
                let found = LinkConfirmation.count(in: message), found != count
            else { throw error }
            // None to link is nothing to ask about.
            if found > 0 { return LinkConfirmation(count: found, activates: activates) }
            return try await confirmed(0, activates: activates, mayLink, request)
        }
    }

    // MARK: Links

    /// The links a rule made that still stand, the newest first.
    public func links(of rule: Rule) async throws -> [RuleLink] {
        try await server.ask(.get("/rules/\(rule.id)/links")).elements.map(RuleLink.init)
    }

    public func undo(_ link: RuleLink) async throws { try await server.write(link.undoing) }
}
