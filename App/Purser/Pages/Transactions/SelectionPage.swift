import AppKit
import PurserKit
import SwiftUI

/// The transactions a link names: an answer of the agent as rows, with its note.
final class SelectionPage: TransactionRowsPage, Page {
    let model: SelectionModel?
    private var following: Task<Void, Never>?

    init(route: Route, context: PageContext) {
        var selection = TransactionSelection(ids: [])
        if case .selection(let named) = route { selection = named }
        model = SelectionModel(selection, session: context.session)
        super.init(
            name: "selection", context: context,
            parts: model.map {
                Parts(
                    accounts: $0.accounts, asker: $0.asker, changes: $0.changes,
                    editors: $0.editors)
            })
        // The link's own order says something; a header puts the rows in another.
        table.onSort = nil
        table.offerRows = { [weak self] in self?.offer($0) }
    }

    deinit { following?.cancel() }

    var pageTitle: String { "Selected transactions" }
    var pageSubtitle: String? { nil }
    var views: [PageView] { [] }
    var currentView: String? {
        get { nil }
        set {}
    }
    var toolbarCommands: [CommandID] { [] }

    var agentFilters: JSONValue? {
        model.map { ["id": .array($0.selection.ids.map { .string($0) })] }
    }

    func saveState() -> Data? { table.saveState() }
    func restoreState(_ data: Data) { table.restoreState(data) }

    /// A search is of every account: these rows are few.
    func search(_ text: String) {}

    override func viewDidLoad() {
        super.viewDidLoad()
        guard let model else { return }
        show(
            header: SelectionHeader(model: model, notes: editing.notes), label: "Note")
        model.onRows = { [weak self] in self?.drawRows() }
        model.onTotals = { [weak self] in self?.table.refreshStatus() }
        model.start()
        following = Task { [weak self, model] in
            struct Seen: Equatable, Sendable {
                let problem: ErrorWords?
                let count: Int?
            }
            for await now in Observations({
                Seen(problem: model.problem, count: model.rows?.count)
            }) {
                guard let self else { return }
                if let problem = now.problem {
                    table.show(empty: problem.sentence, button: ("Try Again", model.tryAgain))
                } else if now.count == nil {
                    table.show(empty: "")
                } else {
                    table.show(empty: "This link names no transactions.")
                }
            }
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        model?.resume()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        model?.pause()
    }

    override func drawRows() {
        guard let model, model.accounts.isReady, let rows = model.rows else { return }
        renewWriting()
        table.setRows(rows.compactMap(item))
    }

    override func follow(_ replaced: [String: String]) { model?.follow(replaced) }
    override func readAgain(_ now: (id: String, day: LedgerDay)?) { model?.tryAgain() }
    override var totals: SelectionTotaller.State { model?.totals ?? .none }
    override func selectionChanged() {
        model?.select(.rows(Set(selectedRows.map(\.row.id))))
    }
}

extension SelectionPage: CommandChecking {
    func canPerform(_ command: CommandID) -> Bool { canPerformOnRows(command) }
    func commandTitle(_ command: CommandID) -> String? { titleOnRows(command) }
    func commandStatus(_ command: CommandID) -> CommandStatus? { statusOnRows(command) }
    func isOn(_ command: CommandID) -> Bool { command == .showMemos && shown.showsMemos }
    func perform(_ command: CommandID) { performOnRows(command) }
}

private struct SelectionHeader: View {
    let model: SelectionModel
    let notes: EditNotes

    var body: some View {
        if let note = model.selection.note {
            Text(note)
                .textSelection(.enabled)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
        }
        if notes.notice != nil {
            EditNoticeLine(notes: notes).padding(.horizontal, 16).padding(.vertical, 8)
        }
        AskLine(asker: model.asker)
    }
}
