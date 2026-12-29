import Foundation

/// Where an item or a reference opens, once the person clicks it.
public enum AgentDestination: Hashable, Sendable {
    case page(Route)
    /// A pane of the Settings window, by its ID.
    case settings(String)
}

/// An item that cannot be opened, in a sentence.
struct AgentItemProblem: LocalizedError, Hashable {
    let errorDescription: String?

    static let noRegister = AgentItemProblem(
        errorDescription: "No register is available for this transaction.")
    static let noPage = AgentItemProblem(errorDescription: "This saved page is unavailable.")
}

extension JSONValue {
    /// The side of a transaction that its own register shows, from the transaction's own read.
    var ownPosting: JSONValue? {
        let path = self["account_path"]
        return self["postings"]?.elements.first { $0["account_path"] == path }
    }
}

extension PurserClient {
    /// Where a reference of an answer opens. Asks the server where the row is.
    func destination(of reference: AgentReference) async throws -> AgentDestination {
        switch reference.kind {
        case "transaction": try await register(of: reference.id)
        case "account": .page(.account(reference.id, transaction: nil))
        case "budget": .page(.budget(BudgetLink(budget: reference.id)))
        case "schedule": .page(.schedule(reference.id, occurrence: nil))
        case "category": .settings("categories")
        case "rule": .settings("rules")
        case "holding": try await holding(reference.id)
        case "lot": try await holding(ofLot: reference.id)
        default: throw AgentItemProblem.noPage
        }
    }

    /// Where an item of a question opens.
    func destination(of item: AgentAnchor) async throws -> AgentDestination {
        func text(_ key: String) -> String? { item.anchor[key]?.stringValue }
        func period(_ key: String) -> BudgetLink.Period? {
            text(key).flatMap(BudgetLink.Period.init)
        }
        let account = text("account_id")
        let symbol = text("symbol")
        /// The holding, the account or the page of all investments, whichever it is about.
        var investments: AgentDestination {
            guard let account else { return .page(.investments) }
            if let symbol { return .page(.holding(account: account, symbol: symbol)) }
            return .page(.account(account, transaction: nil))
        }
        switch item.kind {
        case "transaction":
            guard let id = text("transaction_id") else { throw AgentItemProblem.noRegister }
            if let account { return .page(.account(account, transaction: id)) }
            return try await register(of: id)
        case "page":
            guard let path = text("route"),
                let route = Route(webPath: path, query: Route.query(item.anchor["filters"]))
            else { throw AgentItemProblem.noPage }
            return .page(route)
        case "budget_line":
            return .page(.budget(BudgetLink(budget: text("budget_id"), period: period("period"))))
        case "schedule_item":
            guard let schedule = text("schedule_id") else { return .page(.bills) }
            return .page(.schedule(schedule, occurrence: text("occurrence_date")))
        case "sell_estimate":
            guard let position = text("position_id") else { return .page(.investments) }
            return try await holding(position)
        case "account", "figure", "performance_breakdown", "holding", "lot", "allocation",
            "tax_summary", "sale":
            return investments
        case "chart":
            switch text("chart") {
            case "net_worth": return .page(.overview)
            case "spending":
                // The days of the chart, or a period by its name.
                let days = item.anchor["range"]
                let (start, end) = (days?["start"]?.stringValue, days?["end"]?.stringValue)
                return .page(
                    .spending(
                        matching: SpendingQuery(
                            period: SpendingPeriod(
                                webName: start == nil ? text("range") : "custom", start: start,
                                end: end), category: text("category"))))
            case "budget":
                return .page(
                    .budget(BudgetLink(budget: text("budget_id"), period: period("range"))))
            case "forecast":
                guard let account else { return investments }
                return .page(
                    Route(
                        webPath: Route.account(account, transaction: nil).webPath,
                        query: [("forecast", text("range") ?? "")]) ?? .investments)
            default: return investments
            }
        default: throw AgentItemProblem.noPage
        }
    }

    private func register(of transaction: String) async throws -> AgentDestination {
        let row = try await get(.get("/transactions/\(transaction)"), as: JSONValue.self)
        guard let account = row.ownPosting?["account_id"]?.stringValue else {
            throw AgentItemProblem.noRegister
        }
        return .page(.account(account, transaction: transaction))
    }

    /// An open holding by its position. One that was sold has no page of its own.
    private func holding(_ position: String) async throws -> AgentDestination {
        let holdings = try await get(.get("/holdings"), as: JSONValue.self).elements
        guard let holding = holdings.first(where: { $0["position_id"]?.stringValue == position }),
            let account = holding["account_id"]?.stringValue,
            let symbol = holding["symbol"]?.stringValue
        else { return .page(.investments) }
        return .page(.holding(account: account, symbol: symbol))
    }

    private func holding(ofLot id: String) async throws -> AgentDestination {
        let lot = try await get(.get("/lots/\(id)"), as: JSONValue.self)
        guard let position = lot["position_id"]?.stringValue else { return .page(.investments) }
        return try await holding(position)
    }
}
