extension Reads {
    /// Reads a chart, now and whenever it changes. As with `watch`, the last chart is still the one
    /// to show after a failure.
    public func watchChart(
        _ chart: ChartRequest, values: Values,
        _ onValue: @escaping @MainActor (Result<any ChartModel, PurserError>) -> Void
    ) -> Watch {
        switch chart {
        case .balance:
            watch(chart.request, as: BalanceRead.self) {
                onValue($0.map { BalanceModel($0, values: values) })
            }
        case .netWorth:
            watch(chart.request, as: NetWorthRead.self) {
                onValue($0.map { NetWorthModel($0, values: values) })
            }
        case .spending:
            watch(chart.request, as: SpendingRead.self) {
                onValue($0.map { SpendingModel($0, values: values) })
            }
        case .budget:
            watch(chart.request, as: BudgetRead.self) {
                onValue($0.map { BudgetModel($0, values: values) })
            }
        }
    }
}

extension ChartRequest {
    /// The web's sentence for a chart that did not load. `forecast`: only the forecast is missing,
    /// and the history shows.
    public func failure(_ sentence: String, forecast: Bool) -> String {
        let what =
            switch self {
            case .balance: forecast ? "the forecast" : "the balance chart"
            case .netWorth: "the net worth history"
            case .spending: "spending"
            case .budget: "the chart"
            }
        return "Could not load \(what): \(sentence)"
    }
}
