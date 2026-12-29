import PurserKit
import SwiftUI

/// What is applied to the list, and how the last request to the AI went.
struct TransactionsHeader: View {
    @Bindable var model: TransactionsModel
    let session: AppSession
    let notes: EditNotes
    let clear: () -> Void
    let open: (TransactionsModel.AddedRow) -> Void

    var body: some View {
        let options = model.filterOptions(today: session.today)
        if !model.pageFilter.tokens(options).isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                FilterTokens(filter: $model.pageFilter, options: options)
                Button("Clear All", action: clear)
                    .buttonStyle(.link)
                    .fixedSize()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        if let row = model.unseen {
            let words = "\(saved ?? "Saved.") The rows shown here do not include it."
            HStack(spacing: 8) {
                Text(words)
                Spacer()
                Button("Open in Register") { open(row) }
                Button("Done") {
                    model.forgetUnseen()
                    if saved != nil { notes.forget() }
                }
            }
            .controlSize(.small)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .accessibilityElement(children: .contain)
            .onAppear { AccessibilityNotification.Announcement(words).post() }
        }
        if notes.notice != nil, model.unseen == nil || saved == nil {
            EditNoticeLine(notes: notes).padding(.horizontal, 16).padding(.vertical, 8)
        }
        AskLine(asker: model.asker)
    }

    /// What a new row's save says, which one line says with where the row is.
    private var saved: String? { notes.notice.flatMap { $0.undo == nil ? $0.words : nil } }
}

/// While the AI is asked, and what came of it. The rows say it one by one.
struct AskLine: View {
    let asker: CategoryAsker

    var body: some View {
        if asker.isAsking || asker.summary != nil {
            HStack(spacing: 8) {
                if asker.isAsking {
                    ProgressView().controlSize(.small)
                    Text("Asking the AI…")
                } else if let summary = asker.summary {
                    Text(summary).textSelection(.enabled)
                    Spacer()
                    Button("Hide Answers") { asker.forget() }.controlSize(.small)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .accessibilityElement(children: .contain)
        }
    }
}

/// The page's filter, as the kit's Filter button and tokens take it.
extension TransactionsModel {
    private static let status = "status"
    private static let account = "account"
    private static let category = "category"
    private static let payee = "payee"
    private static let review = "review"
    private static let voided = "voided"

    func filterOptions(today: LedgerDay?) -> FilterOptions {
        let list = accounts.accounts
        // Pending and Posted narrow All Activity; the other views are a status already.
        let statuses: [FilterChoice] =
            filters.rows.view == .all
            ? [
                .one(
                    Self.status, "Status",
                    of: [
                        .init(value: "pending", label: "Pending"),
                        .init(value: "posted", label: "Posted"),
                    ])
            ] : []
        let review = reviewCount > 0 ? "Needs Review (\(reviewCount.formatted()))" : "Needs Review"
        return FilterOptions(
            accounts: AccountFilter.Account.list(list), today: today,
            choices: [
                .one(Self.account, "Account", from: CategoryList(filteringBy: list)),
                .one(
                    Self.category, "Category",
                    from: CategoryList(
                        categories: accounts.categories, accounts: [], account: nil,
                        offer: .init(transfers: false))),
                .payee(Self.payee, "Payee"),
            ] + statuses + [.toggle(Self.review, review), .toggle(Self.voided, "Show Voided")])
    }

    var pageFilter: PageFilter {
        get {
            var filter = PageFilter()
            filter.accounts = filters.accounts
            filter.dates = filters.rows.dates
            filter.choices[Self.account] = filters.account
            filter.choices[Self.category] = filters.category
            filter.choices[Self.payee] = filters.payee
            filter.choices[Self.status] = filters.rows.status?.rawValue
            if filters.rows.needsReview { filter.choices[Self.review] = FilterChoice.on }
            if filters.rows.showsVoided { filter.choices[Self.voided] = FilterChoice.on }
            return filter
        }
        set {
            var new = filters
            new.accounts = newValue.accounts
            new.account = newValue.choices[Self.account]
            new.category = newValue.choices[Self.category]
            new.payee = newValue.choices[Self.payee]
            new.rows.dates = newValue.dates
            new.rows.status = newValue.choices[Self.status].flatMap(RegisterFilters.Status.init)
            new.rows.needsReview = newValue.choices[Self.review] != nil
            new.rows.showsVoided = newValue.choices[Self.voided] != nil
            filters = new
        }
    }
}

struct TransactionsFilterButton: View {
    @Bindable var model: TransactionsModel
    let session: AppSession

    var body: some View {
        FilterButton(
            filter: $model.pageFilter, options: model.filterOptions(today: session.today)
        )
        .environment(\.values, session.values)
        .environment(\.payeeNames, session.client.map(PayeeNames.init))
    }
}
