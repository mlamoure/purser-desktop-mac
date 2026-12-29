import AppKit
import PurserKit
import SwiftUI

/// What investments are made of, of every account on Investments or of one on its own page.
final class AllocationController: AnalysisController, InvestmentView {
    let model: AllocationModel
    let mix: AnalysisList<MixColumn>
    let location: AnalysisList<LocationColumn>

    init(_ place: InvestmentPlace) {
        let session = place.context.session
        guard
            let model = AllocationModel(
                account: place.account, choices: place.choices, session: session)
        else { fatalError("a page is only made while there is a server") }
        self.model = model
        let values = session.values
        mix = AnalysisList(
            "allocation.mix", label: "Asset Mix", rows: ("class", "classes"),
            columns: [
                (.name, MixColumn.name.title, .text, 300),
                (.value, MixColumn.value.title, .amount, 110),
                (.share, MixColumn.share.title, .amount, 80),
                (.target, MixColumn.target.title, .amount, 80),
                (.drift, MixColumn.drift.title, .amount, 180),
                (.from, MixColumn.from.title, .text, 130),
            ], isOutline: true, defaults: session.preferences)
        location = AnalysisList(
            "allocation.location", label: "Where Each Class Sits", rows: ("class", "classes"),
            columns: LocationColumn.allCases.map {
                ($0, $0.title(values), $0 == .name ? .text : .amount, $0 == .name ? 200 : 150)
            }, defaults: session.preferences)
        super.init(place, accounts: model.accounts, lists: ["mix": mix, "location": location])
        setUp(mix)
        setUp(location)
    }

    override func loadView() {
        view = NSHostingView(
            rootView: AllocationView(
                model: model, mix: mix, location: location, session: session,
                actions: AllocationView.Actions(
                    ask: { [weak self] in self?.perform($0, about: [$1]) },
                    perform: { [weak self] in
                        CommandCenter.shared.perform($0, from: self?.view.window)
                    },
                    classify: { [weak self] in self?.classify($0) },
                    showUnclassified: { [weak self] in self?.showUnclassified() },
                    haveAgentClassify: { [weak self] in self?.haveAgentClassify() })))
        view.setAccessibilityLabel("Allocation")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        model.start()
        follow { [model] in model.canSetTarget }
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

    // MARK: Commands

    func canPerform(_ command: CommandID) -> Bool {
        switch command {
        case .setTarget: model.canSetTarget
        case .classifyHolding: model.canClassify && holding != nil
        default: false
        }
    }

    func perform(_ command: CommandID) {
        guard canPerform(command) else { return }
        if command == .setTarget, let form = model.targetForm() {
            show(form)
        } else if command == .classifyHolding, let holding {
            classify(holding)
        }
    }

    private func classify(_ holding: ClassifiedHolding) {
        if let form = model.form(for: holding) { show(form) }
    }

    private func show(_ form: MixForm) {
        guard let window = view.window else { return }
        MixSheet(form: form) { try await UndoableWrite.irreversibly(in: window, $0) }
            .environment(\.values, session.values)
            .present(in: window)
    }

    /// Opens the class to its holdings and goes to the first that has no button.
    private func showUnclassified() {
        let rows = model.rows.first { $0.id == AssetClass.unclassified.rawValue }?.children ?? []
        let buttons = Set(model.unclassified?.holdings.map(\.symbol) ?? [])
        guard let row = rows.first(where: { !buttons.contains($0.holding?.symbol ?? "") }) else {
            return
        }
        mix.table.select(row.id, scroll: true)
        view.window?.makeFirstResponder(mix.table.table)
    }

    private func haveAgentClassify() {
        (view.window?.windowController as? MainWindowController)?.agentPane?
            .askForChange(AllocationModel.classifyRequest, about: model.unclassifiedAnchors)
    }

    // MARK: State

    func saveState() -> Data? { state(["location": model.location.rawValue]) }

    func restoreState(_ data: Data) {
        model.location =
            restore(data)["location"].flatMap(LocationGrouping.init) ?? model.location
    }
}
