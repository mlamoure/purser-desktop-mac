import AppKit
import PurserKit
import SwiftUI

/// How investments did over a period, of every account on Investments or of one on its own page.
final class PerformanceController: AnalysisController, InvestmentView {
    let model: PerformanceModel
    let steps: AnalysisList<StepColumn>
    let breakdown: AnalysisList<BreakdownColumn>

    init(_ place: InvestmentPlace) {
        let session = place.context.session
        guard
            let model = PerformanceModel(
                account: place.account, choices: place.choices, session: session)
        else { fatalError("a page is only made while there is a server") }
        self.model = model
        steps = AnalysisList(
            "performance.steps", label: "Where the Change Came From", rows: ("step", "steps"),
            columns: [
                (.name, StepColumn.name.title, .text, 260), (.bar, "", .custom, 320),
                (.amount, StepColumn.amount.title, .amount, 120),
            ], sortable: false, defaults: session.preferences)
        breakdown = AnalysisList(
            "performance.breakdown", label: "Who Did the Work", rows: ("row", "rows"),
            columns: BreakdownColumn.allCases.map {
                ($0, $0.title, $0 == .name ? .text : .amount, $0 == .name ? 240 : 110)
            }, defaults: session.preferences)
        super.init(
            place, accounts: model.accounts, lists: ["steps": steps, "breakdown": breakdown])
        setUp(steps)
        setUp(breakdown)
        // Names have their fund under them, and money added what came with an account.
        breakdown.table.linesPerRow = 2
    }

    override func loadView() {
        view = NSHostingView(
            rootView: PerformanceView(
                model: model, steps: steps, breakdown: breakdown, session: session,
                actions: PerformanceView.Actions(
                    ask: { [weak self] in self?.perform($0, about: [$1]) },
                    go: { [weak self] in self?.go(to: $0) })))
        view.setAccessibilityLabel("Performance")
    }

    private func go(to place: PerformanceNotice.Place) {
        switch place {
        case .allocation: show(view: "allocation")
        case .marketData: (NSApp.delegate as? AppDelegate)?.showSettings(pane: "market-data")
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        model.start()
        follow { false }
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        model.resume()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        model.pause()
    }

    var agentFilters: JSONValue? { model.filters }

    func saveState() -> Data? {
        state(["mode": model.mode.rawValue, "grouping": model.grouping.rawValue])
    }

    func restoreState(_ data: Data) {
        let choices = restore(data)
        model.mode = choices["mode"].flatMap(PerformanceChartMode.init) ?? model.mode
        if let grouping = choices["grouping"].flatMap(HoldingsGrouping.init),
            model.groupings.contains(grouping)
        {
            model.grouping = grouping
        }
    }
}
