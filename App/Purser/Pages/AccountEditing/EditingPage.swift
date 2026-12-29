import AppKit
import PurserKit

/// A page whose rows `AccountEditing` changes: an account's own, or a list across accounts, where
/// each row is changed as on the page of its account.
@MainActor protocol EditingPage: NSViewController {
    var context: PageContext { get }
    var session: AppSession { get }
    var table: TableController<RegisterItem> { get }
    var selectedRows: [RegisterItem] { get }
    /// The rows of the menu that is open, for the agent.
    var pointedAt: [RegisterItem]? { get set }
    func showDetails(of item: RegisterItem)
    func item(_ row: RegisterTransaction) -> RegisterItem?
    /// Draws every row that was read again.
    func drawRows()
    /// Rows have other recommendations.
    var onRecommendations: (() -> Void)? { get set }

    /// Of the account a row is listed under.
    func editor(of row: RegisterTransaction) -> RegisterEditor?

    /// The person may enter a transaction here now.
    var canAdd: Bool { get }
    /// Why nobody can, where the reason is worth saying.
    var whyNotAdd: String? { get }
    /// Of the account a new row starts on, or nil where the person has to choose one.
    var newEditor: RegisterEditor? { get }
    /// The accounts a new row can be put on. Nil on an account's own page.
    var accountEditors: AccountEditors? { get }
    /// Rows dated ahead are in another view of the page than the one that is shown.
    var hidesPlans: Bool { get }
    /// Selects a row that was just added.
    func reveal(_ id: String, on day: LedgerDay, account: String)
    /// Reads the list again after another change got in first, and selects the row that has the
    /// place of the old one now.
    func readAgain(_ now: (id: String, day: LedgerDay)?)
}

extension AccountPage: EditingPage {
    var onRecommendations: (() -> Void)? {
        get { model?.editor.onRecommendations }
        set { model?.editor.onRecommendations = newValue }
    }
    func item(_ row: RegisterTransaction) -> RegisterItem? {
        model?.context.map {
            RegisterItem(row, canWrite: session.person?.canWrite != false, in: $0)
        }
    }
    func drawRows() { model?.onContext?() }

    func editor(of row: RegisterTransaction) -> RegisterEditor? { model?.editor }
    var canAdd: Bool { model?.editor.canAdd == true }
    var whyNotAdd: String? {
        model?.account?.isClosed == true ? "This account is closed." : nil
    }
    var newEditor: RegisterEditor? { model?.editor }
    var accountEditors: AccountEditors? { nil }
    var hidesPlans: Bool { model.map { $0.filters.view != .upcoming } ?? false }
    func reveal(_ id: String, on day: LedgerDay, account: String) { model?.reveal(id, on: day) }
    func readAgain(_ now: (id: String, day: LedgerDay)?) {
        model?.tryAgain()
        if let now { model?.reveal(now.id, on: now.day) }
    }
}
