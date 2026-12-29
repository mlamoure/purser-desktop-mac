import Foundation

extension SyntheticBackend {
    /// What the Settings panes for connections, categories, rules and market data read and write.
    /// It comes after the pages that answer some of the same paths, and leaves them theirs.
    func answerSettingsData(_ settings: SyntheticSettings) {
        // The files are part of the package, and a test reads them.
        guard let settings = try? SyntheticSettingsData(settings) else {
            preconditionFailure("unreadable fixtures in Settings/")
        }
        /// What answered a path before.
        func earlier(_ path: String) -> Handler {
            handler(of: path) ?? { throw SyntheticRefusal.unanswered($0) }
        }
        answerConnections(settings, earlier)

        answer("/categories", with: settings.categories)
        answer("/categories/{id}", with: settings.category)
        let rules = earlier("/rules")
        answer("/rules") { request in try settings.rules { try rules(request) } }
        let state = earlier("/rules/{id}/state")
        answer("/rules/{id}/state") { try settings.changeRule($0) ?? state($0) }
        answer("/rules/{id}") {
            guard let answer = try settings.changeRule($0) else {
                throw SyntheticRefusal.unanswered($0)
            }
            return answer
        }
        answer("/rules/{id}/links", with: settings.links)
        answer("/transactions/{id}/unlink-transfer", with: settings.unlink)

        answer("/config/ai/models") { try settings.recorded($0, "ai-models") }
        answer("/config/ai/test") { try settings.recorded($0, "ai-test") }
        answer("/prices/status", fixture: "Settings/price-status")
        answer("/prices/fetch") { try settings.recorded($0, "prices-fetched") }
        answer("/prices/test", with: settings.test)
        answer("/prices/symbols", with: settings.symbols)
        answer("/prices/symbols/{symbol}", with: settings.symbol)
        answer("/prices/symbols/{symbol}/provider-closes", with: settings.dropCloses)
    }

    private func answerConnections(
        _ settings: SyntheticSettingsData, _ earlier: (String) -> Handler
    ) {
        let connections = earlier("/connections")
        answer("/connections") { request in
            try settings.connections(request) { try connections(request) }
        }
        answer("/connections/inventory", with: settings.inventory)
        answer("/connections/{id}/discovered", with: settings.discovered)
        answer("/connections/{id}/ignore", with: settings.ignore)
        answer("/connections/{id}/map", with: settings.map)
        answer("/connections/{id}/remove", with: settings.remove)
        answer("/connections/{id}/backfill") { try settings.fetch($0, "older") }
        answer("/connections/{id}/refetch") { try settings.fetch($0, "refetched") }
        let account = earlier("/accounts/{id}")
        answer("/accounts/{id}") { try settings.account($0, account) }
        let accounts = earlier("/accounts")
        answer("/accounts") { request in
            request.value("include_proposed_feed_start") == "true"
                ? try settings.accounts(request) : try accounts(request)
        }
    }
}
