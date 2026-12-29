import Observation
import PurserKit
import SwiftUI

/// Whether the Accounts page lists hidden and closed accounts too.
@MainActor @Observable
final class AccountsFilter {
    static let hidden = "hidden"
    static let closed = "closed"
    static let options = FilterOptions(choices: [
        .toggle(hidden, "Show Hidden"), .toggle(closed, "Show Closed"),
    ])

    var filter = PageFilter() { didSet { if filter != oldValue { onChange() } } }
    @ObservationIgnored var onChange: () -> Void = {}

    var showsHidden: Bool { filter.choices[Self.hidden] != nil }
    var showsClosed: Bool { filter.choices[Self.closed] != nil }

    func set(hidden: Bool, closed: Bool) {
        var new = PageFilter()
        if hidden { new.choices[Self.hidden] = FilterChoice.on }
        if closed { new.choices[Self.closed] = FilterChoice.on }
        filter = new
    }

    func toggle(_ id: String) {
        filter.choices[id] = filter.choices[id] == nil ? FilterChoice.on : nil
    }
}

struct AccountsFilterButton: View {
    @Bindable var filters: AccountsFilter

    var body: some View {
        FilterButton(filter: $filters.filter, options: AccountsFilter.options)
    }
}

struct AccountsTokens: View {
    @Bindable var filters: AccountsFilter

    var body: some View {
        FilterTokens(filter: $filters.filter, options: AccountsFilter.options)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
