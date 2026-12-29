import PurserKit
import SwiftUI

/// The account page's filter, as the kit's Filter button and tokens take it.
extension AccountPageModel {
    private static let status = "status"
    private static let review = "review"
    private static let voided = "voided"

    func filterOptions(today: LedgerDay?) -> FilterOptions {
        // Pending and Posted narrow All Activity; the other views are a status already.
        let statuses: [FilterChoice] =
            filters.view == .all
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
            today: today,
            choices: statuses + [.toggle(Self.review, review), .toggle(Self.voided, "Show Voided")])
    }

    var pageFilter: PageFilter {
        get {
            var filter = PageFilter()
            filter.dates = filters.dates
            filter.choices[Self.status] = filters.status?.rawValue
            if filters.needsReview { filter.choices[Self.review] = FilterChoice.on }
            if filters.showsVoided { filter.choices[Self.voided] = FilterChoice.on }
            return filter
        }
        set {
            var new = filters
            new.dates = newValue.dates
            new.status = newValue.choices[Self.status].flatMap(RegisterFilters.Status.init)
            new.needsReview = newValue.choices[Self.review] != nil
            new.showsVoided = newValue.choices[Self.voided] != nil
            filters = new
        }
    }
}

struct AccountFilterButton: View {
    @Bindable var model: AccountPageModel
    let session: AppSession

    var body: some View {
        FilterButton(
            filter: $model.pageFilter, options: model.filterOptions(today: session.today)
        )
        .environment(\.values, session.values)
    }
}
