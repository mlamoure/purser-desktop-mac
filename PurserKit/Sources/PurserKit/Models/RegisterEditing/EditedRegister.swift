import Foundation
import PurserAPI

/// What a `RegisterEditor` has to know of the register whose rows it changes: an account's page, or
/// one account of a list across accounts.
@MainActor protocol EditedRegister: AnyObject {
    /// The account's.
    var id: String { get }
    var canWrite: Bool { get }
    var today: LedgerDay? { get }
    var sessionValues: Values { get }
    /// Nil until the account and the names are read.
    var context: RegisterContext? { get }
    var categories: [Components.Schemas.AccountOut]? { get }
    var accounts: [Components.Schemas.AccountOut]? { get }
    var edited: EditedAccount? { get }
    /// This app changes the row itself, so it does not glow.
    func touched(_ id: String)
}

/// The account of a register, as far as changing its rows depends on it.
struct EditedAccount: Hashable, Sendable {
    let fed: FedAccount
    let currency: String
    let isClosed: Bool
    /// A brokerage account whose holdings the bank feed reports.
    let takesHoldingsFromFeed: Bool

    var path: String { fed.path }
    var name: String { fed.name }

    init(_ account: RegisterAccount) {
        fed = FedAccount(
            path: account.path, name: account.name, type: account.type, hasFeed: account.hasFeed)
        currency = account.currency
        isClosed = account.isClosed
        takesHoldingsFromFeed = account.type == "brokerage" && account.holdingsSource == "feed"
    }

    init(_ account: Components.Schemas.AccountOut) {
        fed = FedAccount(account)
        currency = account.currency
        isClosed = account.closedAt != nil
        takesHoldingsFromFeed =
            account._type == "brokerage" && account.holdingsSource?.value1 == .feed
    }
}

extension FedAccount {
    init(_ account: Components.Schemas.AccountOut) {
        self.init(
            path: account.path, name: account.name, type: account._type,
            hasFeed: account.feedProvider != nil)
    }
}

extension AccountPageModel: EditedRegister {
    var edited: EditedAccount? { account.map(EditedAccount.init) }
}

/// One account's rows in a list across accounts. Nothing of the account is kept: what it is now is
/// looked up each time.
@MainActor private final class ListedRegister: EditedRegister {
    let id: String
    private let listed: RowAccounts
    private let changes: RowChanges

    init(_ id: String, in listed: RowAccounts, changes: RowChanges) {
        self.id = id
        self.listed = listed
        self.changes = changes
    }

    var canWrite: Bool { changes.canWrite }
    var today: LedgerDay? { listed.today }
    var sessionValues: Values { listed.sessionValues }
    var context: RegisterContext? { edited.map { listed.context(path: $0.path) } }
    var categories: [Components.Schemas.AccountOut]? { listed.categories }
    var accounts: [Components.Schemas.AccountOut]? { listed.accounts }
    var edited: EditedAccount? {
        listed.isReady ? listed.account(id: id).map(EditedAccount.init) : nil
    }
    func touched(_ id: String) { changes.touched(id) }
}

/// The editors of a list across accounts: each account's rows are changed by an editor of that
/// account, as on its own page.
@MainActor public final class AccountEditors {
    /// The rows' recommendations changed.
    public var onRecommendations: (() -> Void)?

    private let accounts: RowAccounts
    private let changes: RowChanges
    private let client: PurserClient
    private let reads: Reads
    private var editors: [String: (register: ListedRegister, editor: RegisterEditor)] = [:]
    private var isPaused = false
    private var telling: Task<Void, Never>?

    init(accounts: RowAccounts, changes: RowChanges, client: PurserClient, reads: Reads) {
        self.accounts = accounts
        self.changes = changes
        self.client = client
        self.reads = reads
    }

    isolated deinit { telling?.cancel() }

    /// Of the account a row is listed under. Nil for a row of an account that was never listed.
    public func editor(of row: RegisterTransaction) -> RegisterEditor? {
        accounts.account(of: row).map { editor($0.id) }
    }

    /// Nil for an account that takes no new row.
    public func editor(forNewOn account: String) -> RegisterEditor? {
        guard let known = accounts.account(id: account) else { return nil }
        let editor = editor(known.id)
        return editor.canAdd ? editor : nil
    }

    private func editor(_ id: String) -> RegisterEditor {
        if let known = editors[id] { return known.editor }
        let register = ListedRegister(id, in: accounts, changes: changes)
        let editor = RegisterEditor(page: register, client: client, reads: reads)
        editors[id] = (register, editor)
        editor.onRecommendations = { [weak self] in self?.tell() }
        editor.start()
        if isPaused { editor.pause() }
        return editor
    }

    /// Every account's editor hears of the same answer: the rows are drawn once for all of them,
    /// and never while they are being drawn.
    private func tell() {
        guard telling == nil else { return }
        telling = Task { [weak self] in
            self?.telling = nil
            self?.onRecommendations?()
        }
    }

    func pause() {
        isPaused = true
        for (_, editor) in editors.values { editor.pause() }
    }

    func resume() {
        isPaused = false
        for (_, editor) in editors.values { editor.resume() }
    }

    // MARK: A new row, before its account is chosen

    private var open: [Components.Schemas.AccountOut] {
        accounts.accounts.filter { $0.closedAt == nil }
    }

    public var canAdd: Bool {
        changes.canWrite && accounts.isReady && accounts.today != nil && !open.isEmpty
    }

    /// The accounts that take new transactions, by their identifiers.
    public var choices: CategoryList { CategoryList(filteringBy: open) }

    public func categories(moneyIn: Bool) -> CategoryList {
        CategoryList(
            categories: accounts.categories, accounts: accounts.accounts, account: nil,
            offer: .init(moneyIn: moneyIn))
    }

    public var payees: PayeeCompletion { PayeeCompletion(account: nil, client: client) }
}
