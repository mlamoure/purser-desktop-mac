import Foundation
import Observation

/// The Categories pane without a window: the tree, and the AI that files into it.
@MainActor @Observable public final class CategoriesModel {
    /// Expenses and Income, with everything under them.
    public private(set) var roots: [CategoryNode] = []
    public private(set) var hasRead = false
    public private(set) var failure: ErrorWords?
    /// Nil for a member, and until it is read.
    public private(set) var config: ServerConfig?
    public private(set) var status: AIStatus?
    public let isAdministrator: Bool
    public let canWrite: Bool

    @ObservationIgnored private let server: SettingsServer
    @ObservationIgnored private var watches: [Watch] = []

    public convenience init?(session: AppSession) {
        guard let server = SettingsServer(session) else { return nil }
        self.init(server)
    }

    init(_ server: SettingsServer) {
        self.server = server
        isAdministrator = server.isAdministrator
        canWrite = server.canWrite
        watches = [
            server.watch("/categories") { [weak self] result in
                switch result {
                case .success(let answer):
                    self?.roots = CategoryNode.tree(answer.elements)
                    self?.hasRead = true
                    self?.failure = nil
                case .failure(let error): self?.failure = ErrorWords(error)
                }
            }
        ]
        guard isAdministrator else { return }
        watches += [
            server.watch("/config") { [weak self] in
                if let answer = try? $0.get() { self?.config = ServerConfig(answer) }
            },
            server.watch("/categorize/status") { [weak self] in
                if let answer = try? $0.get() { self?.status = AIStatus(answer) }
            },
        ]
    }

    public var values: Values { server.values }
    public var ai: AISettings? { config.map(AISettings.init) }

    public func pause() {
        for watch in watches { watch.pause() }
    }
    public func resume() {
        for watch in watches { watch.resume() }
    }

    // MARK: Categories

    /// Returns the ID of the new category.
    public func add(_ category: NewCategory) async throws -> String? {
        try await server.write(category.request).text("id")
    }

    public func delete(_ category: CategoryNode) async throws {
        try await server.write(
            APIRequest(method: "DELETE", path: "/categories/\(category.id)"))
    }

    public func save(_ edit: CategoryEdit) async throws { try await server.write(edit.request) }

    // MARK: Settings

    private func save(_ changes: JSONValue) async throws {
        config = ServerConfig(try await server.write(ServerConfig.change(changes)))
    }

    public func save(reviewsUncategorized: Bool) async throws {
        try await save(["review_uncategorized": .bool(reviewsUncategorized)])
    }

    /// Why a typed limit cannot be saved. Nil when it was.
    public func save(limit typed: String) async throws -> String? {
        guard let limit = Int(wholeNumber: typed), AISettings.limits.contains(limit) else {
            return AISettings.limitProblem
        }
        if limit != ai?.dailyLimit { try await save(["ai_daily_limit": .number(Decimal(limit))]) }
        return nil
    }

    public func save(confidence typed: String) async throws -> String? {
        guard let fraction = AISettings.fraction(typed) else { return AISettings.confidenceProblem }
        if fraction != ai?.minimumConfidence {
            try await save(["ai_min_confidence": .number(fraction)])
        }
        return nil
    }

    // MARK: The provider

    public func providerForm() -> AIProviderForm? { ai.map(AIProviderForm.init) }

    public func save(_ form: AIProviderForm) async throws {
        try await server.hiding([form.key.cleaned]) { try await save(form.changes) }
    }

    public func clearKey() async throws { try await save(["ai_api_key": .null]) }

    /// The models a provider lists, with what it said.
    public func findModels(_ form: AIProviderForm) async throws -> (names: [String], words: String)
    {
        let key = form.key.cleaned
        let answer = try await server.hiding([key]) {
            try await server.ask(.json("POST", "/config/ai/models", form.check))
        }
        return (answer.texts("models"), (answer.text("message") ?? "").hiding(key))
    }

    public func test(_ form: AIProviderForm) async throws -> TestResult {
        let key = form.key.cleaned
        let answer = try await server.hiding([key]) {
            try await server.ask(.json("POST", "/config/ai/test", form.check))
        }
        return TestResult(
            isGood: answer.flag("ok"), words: (answer.text("message") ?? "").hiding(key),
            warning: answer.text("warning")?.hiding(key))
    }
}
