/// What a page of investments looks at: its accounts, its days and what they are compared with.
struct InvestmentQuery: Hashable, Sendable {
    let scope: InvestmentScope
    let period: InvestmentPeriod
    /// The first day of a period of the person's own.
    let start: LedgerDay?
    /// The last day. Nil for today.
    let end: LedgerDay?
    /// Nil for the server's own choice, empty for nothing.
    let benchmarks: [String]?

    @MainActor init(_ scope: InvestmentScope, _ choices: InvestmentChoices) {
        self.scope = scope
        period = choices.period
        start = choices.start
        end = choices.asOf
        benchmarks = choices.benchmarks
    }

    /// The days, as a read asks for them.
    private var days: [(String, String)] {
        [start.map { ("start", $0.iso) } ?? ("period", period.rawValue)]
            + (end.map { [("end", $0.iso)] } ?? [])
    }

    private func compared(most: Int) -> [(String, String)] {
        guard let benchmarks else { return [] }
        return (benchmarks.isEmpty ? ["none"] : Array(benchmarks.prefix(most)))
            .map { ("benchmark", $0) }
    }

    /// The figures, the steps and the chart.
    var performance: APIRequest {
        .get(
            "/investments/performance",
            query: scope.query + days + compared(most: 2) + [("chart", "true")])
    }

    /// The rows of the breakdown, which has room for one comparison.
    func breakdown(by grouping: HoldingsGrouping) -> APIRequest {
        .get(
            "/investments/performance",
            query: scope.query + days + compared(most: 1) + [("breakdown", grouping.rawValue)])
    }

    /// The asset mix over the same days.
    var mixHistory: APIRequest {
        .get("/investments/allocation/history", query: scope.query + days)
    }

    var allocation: APIRequest {
        .get(
            "/investments/allocation",
            query: scope.query + (end.map { [("as_of", $0.iso)] } ?? []))
    }

    // MARK: For the agent

    private var scoped: [String: JSONValue] {
        switch scope {
        case .all: [:]
        case .group(let group): ["group": .string(group)]
        case .account(let account): ["account_id": .string(account)]
        }
    }

    private func asked(_ most: Int) -> [String: JSONValue] {
        var asked = scoped
        asked["period"] = .string(period.rawValue)
        if let start { asked["start"] = .string(start.iso) }
        if let end { asked["end"] = .string(end.iso) }
        if let benchmarks {
            asked["benchmark"] = .array(benchmarks.prefix(most).map(JSONValue.string))
        }
        return asked
    }

    func figure(_ name: String) -> JSONValue {
        .object(asked(2).merging(["kind": "figure", "figure": .string(name)]) { $1 })
    }

    /// `by` is `steps` or a grouping. A row of it is named by its key.
    func breakdown(by: String, row: String? = nil) -> JSONValue {
        var anchor = asked(by == "steps" ? 2 : 1)
        anchor["kind"] = "performance_breakdown"
        anchor["by"] = .string(by)
        if let row { anchor["row"] = .string(row) }
        return .object(anchor)
    }

    /// A chart as it is drawn. `from` and `to` are the days its answer covers.
    func chart(
        _ name: String, from: String, to: String, more: [String: JSONValue] = [:]
    ) -> JSONValue {
        var anchor = scoped.merging(more) { $1 }
        anchor["kind"] = "chart"
        anchor["chart"] = .string(name)
        anchor["range"] = ["start": .string(from), "end": .string(to)]
        return .object(anchor)
    }

    func allocation(_ view: String, _ pick: [String: JSONValue] = [:]) -> JSONValue {
        var anchor = scoped.merging(pick) { $1 }
        anchor["kind"] = "allocation"
        anchor["view"] = .string(view)
        if let end { anchor["as_of"] = .string(end.iso) }
        return .object(anchor)
    }

    /// What the page shows, for a question about the page itself.
    func filters(tab: String, _ more: [String: JSONValue] = [:]) -> JSONValue {
        var filters: [String: JSONValue] = more
        filters["tab"] = .string(tab)
        if case .group(let group) = scope { filters["group"] = .string(group) }
        filters["period"] = .string(period.rawValue)
        if let start { filters["start"] = .string(start.iso) }
        if let end { filters["as_of"] = .string(end.iso) }
        if let benchmarks {
            filters["benchmark"] = .array(
                (benchmarks.isEmpty ? ["none"] : benchmarks).map(JSONValue.string))
        }
        return .object(filters)
    }
}
