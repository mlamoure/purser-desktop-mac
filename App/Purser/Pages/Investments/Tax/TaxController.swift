import AppKit
import PurserKit
import SwiftUI
import UniformTypeIdentifiers

/// The tax view of Investments, and of the page of an account that is taxed.
///
/// The model reads, the tables are in `TaxLists`, and `TaxController+Commands.swift` has what a
/// person can do with a row.
final class TaxController: NSViewController, InvestmentView {
    let place: InvestmentPlace
    let model: TaxModel
    let lists: TaxLists
    var session: AppSession { place.context.session }
    var navigator: any Navigator { place.context.navigator }
    /// What a menu was opened on, while one of its commands is performed.
    var pointedAt: TaxModel.Row?
    var pointedAtAnchor: AgentAnchor?

    private var following: Task<Void, Never>?
    private lazy var yearView: NSView = {
        let content = NSHostingView(rootView: TaxYearPicker(model: model))
        content.sizingOptions = [.intrinsicContentSize]
        return content
    }()

    init(_ place: InvestmentPlace) {
        self.place = place
        let session = place.context.session
        guard
            let model = TaxModel(
                account: place.account, choices: place.choices, session: session)
        else { fatalError("a page is only made while there is a server") }
        self.model = model
        lists = TaxLists(defaults: session.preferences)
        super.init(nibName: nil, bundle: nil)
        // Each table's own: they are answers apart.
        lists.currency = { [model, unowned lists] table in
            table === lists.unsold
                ? model.unsoldCurrency
                : table === lists.sold ? model.soldCurrency : model.currency
        }
        lists.onSelect = { [weak self] in
            self?.view.window?.toolbar?.validateVisibleItems()
        }
        lists.onOpen = { [weak self] in
            self?.open($0, inTab: NSApp.currentEvent?.modifierFlags.contains(.command) == true)
        }
        lists.onPreview = { [weak self] in self?.showDetails(of: $0, in: $1) }
        lists.menu = { [weak self] in self?.menu(for: $0) }
        for (name, action) in [
            (NSOutlineView.itemDidExpandNotification, #selector(rowOpened)),
            (NSOutlineView.itemDidCollapseNotification, #selector(rowClosed)),
        ] {
            NotificationCenter.default.addObserver(
                self, selector: action, name: name, object: lists.unsold.outline)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    isolated deinit { following?.cancel() }

    // MARK: Views

    override func loadView() {
        view = NSHostingView(
            rootView: TaxView(
                model: model, lists: lists, session: session,
                actions: TaxView.Actions(
                    sell: { [weak self] in self?.sell() },
                    importLots: { [weak self] in self?.importLots(of: $0) },
                    ask: { [weak self] command, anchor in
                        self?.perform(command, about: anchor)
                    })))
        view.setAccessibilityLabel("Tax")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        follow()
        model.start()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        model.resume()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        model.pause()
    }

    private func follow() {
        struct Seen: Equatable, Sendable {
            let turning: [TaxModel.Row]
            let unsold: [TaxModel.Row]
            let view: UnsoldView
            let sold: [TaxModel.Row]
            let hasWashSale: Bool
            let years: [Int]
            let year: Int?
            let groups: [String]
            let canExport: Bool
        }
        following = Task { [weak self, model] in
            for await seen in Observations({
                Seen(
                    turning: model.turningLong, unsold: model.unsoldRows, view: model.unsoldShown,
                    sold: model.soldRows,
                    hasWashSale: model.hasWashSale, years: model.years, year: model.year,
                    groups: model.groups, canExport: model.canExport)
            }) {
                guard let self else { return }
                lists.show(turning: seen.turning)
                lists.show(unsold: seen.unsold, seen.view)
                lists.show(sold: seen.sold, hasWashSale: seen.hasWashSale)
                navigator.pageChanged()
            }
        }
    }

    // MARK: Lots of a holding

    private func row(in notification: Notification) -> TaxModel.Row? {
        (notification.userInfo?["NSObject"] as? RowNode<TaxModel.Row>)?.row
    }

    @objc private func rowOpened(_ notification: Notification) {
        lists.measure()
        guard let position = row(in: notification)?.position else { return }
        // After the outline has opened it: the answer can be here already, and changes the lines.
        Task { [model] in model.open(position) }
    }

    @objc private func rowClosed(_ notification: Notification) {
        lists.measure()
        guard let row = row(in: notification), let position = row.position else { return }
        // A list that is drawn anew closes every row and opens them again.
        Task { [weak self] in
            guard let self, !lists.unsold.openPaths.contains(where: { $0.last == row.id }) else {
                return
            }
            model.close(position)
        }
    }

    // MARK: The window

    var groups: [String] { model.groups }
    var toolbarCommands: [CommandID] { model.hasRead && !model.hasNoTaxable ? [.exportFile] : [] }
    /// A choice of one year is none.
    var toolbarFilter: NSView? { model.years.count > 1 ? yearView : nil }
    var filterChoice: AnyView? {
        model.years.count > 1 ? AnyView(TaxYearPicker(model: model)) : nil
    }

    var filterMenu: [NSMenuItem] {
        model.years.count > 1 ? TaxYearPicker(model: model).menuItems : []
    }

    /// The rows that are selected in the table with the keyboard.
    var selected: [TaxModel.Row] {
        if let pointedAt { return [pointedAt] }
        guard let table = lists.current else { return [] }
        return table.table.selectedRowIndexes.compactMap(table.row(atTableRow:))
    }

    var agentAnchors: [AgentAnchor] {
        if let pointedAtAnchor { return [pointedAtAnchor] }
        let rows = selected.compactMap(\.anchor)
        if !rows.isEmpty { return rows }
        return model.anchor.map { [$0] } ?? []
    }

    var agentFilters: JSONValue? { model.filters }

    // MARK: State

    private struct State: Codable {
        var year: Int?
        var view: UnsoldView
        var tables: [Data]
    }

    func saveState() -> Data? {
        try? JSONEncoder().encode(
            State(
                year: model.chosenYear, view: model.view,
                tables: lists.all.map { $0.saveState() }))
    }

    func restoreState(_ data: Data) {
        guard let state = try? JSONDecoder().decode(State.self, from: data) else { return }
        model.chosenYear = state.year
        model.view = state.view
        for (table, state) in zip(lists.all, state.tables) { table.restoreState(state) }
    }
}
