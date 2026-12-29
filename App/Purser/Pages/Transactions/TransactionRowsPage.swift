import AppKit
import PurserKit
import SwiftUI

/// Rows of any account under a header: what Transactions and a selection link have in common.
///
/// A page says where its rows come from; the table, the commands on them and what is changed are
/// here and in `TransactionRowsPage+Commands.swift`. One row is changed as on its account's page,
/// by `AccountEditing`.
class TransactionRowsPage: NSViewController, EditingPage {
    /// What a page's model has for its rows.
    struct Parts {
        let accounts: RowAccounts
        let asker: CategoryAsker
        let changes: RowChanges
        let editors: AccountEditors
    }

    let context: PageContext
    let parts: Parts?
    let shown = TransactionTableState()
    let table: TableController<RegisterItem>
    var session: AppSession { context.session }

    private(set) lazy var editing = AccountEditing(self)

    private let header = NSView()
    private var headerHeight: NSLayoutConstraint?
    private var following: Task<Void, Never>?
    /// What the rows are written with, by the path of the account they are on.
    private var writings: [String: RegisterWriting] = [:]

    init(name: String, context: PageContext, parts: Parts?) {
        self.context = context
        self.parts = parts
        table = TableController(
            name: name, columns: TransactionColumns.make(shown, session: context.session),
            children: { $0.lines }, defaults: context.session.preferences)
        super.init(nibName: nil, bundle: nil)
        setUpTable()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    deinit { following?.cancel() }

    // MARK: What the page says

    /// Writes the rows again: they say something else now.
    func drawRows() {}
    /// Rows were replaced by new ones.
    func follow(_ replaced: [String: String]) {}
    func selectionChanged() {}
    var totals: SelectionTotaller.State { .none }

    // MARK: For the editing of a row

    var onRecommendations: (() -> Void)? {
        get { parts?.editors.onRecommendations }
        set { parts?.editors.onRecommendations = newValue }
    }
    func editor(of row: RegisterTransaction) -> RegisterEditor? { parts?.editors.editor(of: row) }

    // A new row is entered where the list is of every account.
    var canAdd: Bool { false }
    var whyNotAdd: String? { nil }
    var newEditor: RegisterEditor? { nil }
    var accountEditors: AccountEditors? { nil }
    var hidesPlans: Bool { false }
    func reveal(_ id: String, on day: LedgerDay, account: String) {}
    func readAgain(_ now: (id: String, day: LedgerDay)?) {}

    // MARK: The table

    private func setUpTable() {
        shown.onMark = { [weak self] in self?.toggleMark(of: [$0]) }
        shown.accountName = { [weak self] item in
            self?.parts?.accounts.account(of: item.row).map(RowAccounts.label)
                ?? item.row.accountPath.map(item.context.names.name)
        }
        shown.answer = { [weak self] item in self?.answer(for: item) }
        table.rowWords = ("transaction", "transactions")
        table.table.setAccessibilityLabel("Transactions")
        table.exportName = "Transactions"
        table.typeSelect = { $0.words.name }
        table.spoken = { [weak self] in self?.spoken($0) ?? $0.spoken }
        table.errorWords = { ErrorWords($0).sentence }
        table.onSelect = { [weak self] _ in
            self?.selectionChanged()
            self?.view.window?.toolbar?.validateVisibleItems()
        }
        table.onPreview = { [weak self] in self?.showDetails(of: $0) }
        table.editors = { [weak self] in self?.editing.editors(for: $0) }
        table.onOpen = { [weak self] in self?.editing.open($0) }
        shown.chip = { [weak self] in self?.editing.chip(for: $0) }
        table.statusText = { [weak self] _ in self?.totalWords() ?? "" }
        table.rowMenu = { [weak self] in self?.menu(for: $0) }
        shown.showsMemos = session.showsMemos
        fitLines()
    }

    /// Two lines for a row where memos or answers of the AI are under the payees.
    func fitLines() {
        table.linesPerRow =
            shown.showsMemos || parts?.asker.answers.isEmpty == false ? 2 : 1
    }

    func item(_ row: RegisterTransaction) -> RegisterItem? {
        guard let parts else { return nil }
        let path = row.accountPath ?? ""
        let writing =
            writings[path]
            ?? RegisterWriting(
                parts.accounts.context(path: path), canWrite: session.person?.canWrite != false)
        writings[path] = writing
        return RegisterItem(row, writing)
    }

    /// The names, the day or the formats are others: every row takes them when it is next drawn.
    func renewWriting() {
        guard let parts else { return }
        for (path, writing) in writings {
            writing.change(
                to: parts.accounts.context(path: path),
                canWrite: session.person?.canWrite != false)
        }
    }

    private func answer(for item: RegisterItem) -> String? {
        parts?.asker.answers[item.row.id]?.words(
            item.context.names, moneyIn: item.row.amount?.isNegative == false,
            values: item.context.values)
    }

    /// The row as its register reads it out, with the account it is on.
    func spoken(_ item: RegisterItem) -> String {
        guard item.line == nil else { return item.spoken }
        return [
            item.spoken, shown.accountName?(item).map { "in \($0)" }, answer(for: item),
            shown.change?(item),
        ].compactMap(\.self).joined(separator: ", ")
    }

    /// The transactions that are selected, each once: a split's line stands for its transaction.
    var selectedRows: [RegisterItem] { AccountPage.transactions(table.selection) }

    private func totalWords() -> String {
        var help: String?
        defer { table.statusLine.toolTip = help }
        switch totals {
        case .none: return ""
        case .adding: return "Adding up…"
        case .total(let totals):
            if totals.withoutAmount > 0 { help = SelectionTotals.notAdded }
            return totals.words(session.values)
        case .failed(let sentence): return sentence
        }
    }

    // MARK: For the agent

    /// Rows a menu was opened on, while one of its agent commands is performed.
    var pointedAt: [RegisterItem]?

    var agentAnchor: AgentAnchor? { agentAnchors.count == 1 ? agentAnchors[0] : nil }

    var agentAnchors: [AgentAnchor] {
        (pointedAt ?? selectedRows).map { item in
            var anchor: [String: JSONValue] = [
                "kind": "transaction", "transaction_id": .string(item.row.id),
            ]
            if let account = parts?.accounts.account(of: item.row) {
                anchor["account_id"] = .string(account.id)
            }
            return AgentAnchor(label: item.words.name, anchor: .object(anchor))
        }
    }

    // MARK: Views

    override func loadView() {
        let view = NSView()
        self.view = view
        addChild(table)
        for part in [header, table.view] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            table.view.topAnchor.constraint(equalTo: header.bottomAnchor),
            table.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            table.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            table.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    /// Puts the page's own lines above the table. Without any the table has all the room.
    func show(header lines: some View, label: String) {
        let content = NSHostingView(
            rootView: PageLines(content: lines) { [weak self] in
                self?.headerHeight?.constant = $0
            }.environment(\.values, session.values))
        // As on an account's page: a wide view's own size has every line unbroken.
        content.sizingOptions = []
        content.setAccessibilityLabel(label)
        content.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(content)
        let height = content.heightAnchor.constraint(equalToConstant: 0)
        headerHeight = height
        NSLayoutConstraint.activate([
            height,
            content.topAnchor.constraint(equalTo: header.topAnchor),
            content.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: header.bottomAnchor),
        ])
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        // It also draws the agent's signs when they change.
        _ = editing
        following = Task { [weak self, parts] in
            struct Seen: Equatable, Sendable {
                let answers: [String: CategoryAnswer]
                let isAsking: Bool
                let isConfigured: Bool?
            }
            var seen: Seen?
            for await now in Observations({
                Seen(
                    answers: parts?.asker.answers ?? [:],
                    isAsking: parts?.asker.isAsking ?? false,
                    isConfigured: parts?.asker.isConfigured)
            }) {
                defer { seen = now }
                guard let self, let seen else { continue }
                if seen.answers != now.answers { drawRows() }
                fitLines()
            }
        }
    }
}

/// The lines above a table, as high as they are at the width they have.
private struct PageLines<Content: View>: View {
    let content: Content
    let heightChanged: (CGFloat) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.height
        } action: {
            heightChanged($0)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}
