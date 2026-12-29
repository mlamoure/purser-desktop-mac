import Observation
import PurserKit
import SwiftUI

/// The type and the account the list is narrowed to.
@MainActor @Observable
final class AttentionFilter {
    private static let account = "account"
    private static let type = "type"

    var filter = PageFilter() {
        didSet {
            if filter.choices[Self.type] != oldValue.choices[Self.type] {
                onType(filter.choices[Self.type])
            }
            if filter.choices[Self.account] != oldValue.choices[Self.account] {
                onAccount(filter.choices[Self.account])
            }
        }
    }
    private(set) var options = FilterOptions()
    @ObservationIgnored var onType: (String?) -> Void = { _ in }
    @ObservationIgnored var onAccount: (String?) -> Void = { _ in }

    func show(_ model: AttentionModel) {
        let types = model.typeChoices.map {
            FilterChoice.Option(value: $0.id, label: "\($0.title) (\($0.count.formatted()))")
        }
        let accounts = model.accountChoices.map {
            FilterChoice.Option(value: $0.id, label: $0.name)
        }
        let new = FilterOptions(choices: [
            .one(Self.type, "Type", of: types), .one(Self.account, "Account", of: accounts),
        ])
        if new != options { options = new }
        var chosen = filter
        chosen.choices[Self.type] = model.type
        chosen.choices[Self.account] = model.account
        if chosen != filter { filter = chosen }
    }
}

struct AttentionFilterButton: View {
    @Bindable var filter: AttentionFilter

    var body: some View { FilterButton(filter: $filter.filter, options: filter.options) }
}

struct AttentionTokens: View {
    @Bindable var filter: AttentionFilter

    var body: some View {
        FilterTokens(filter: $filter.filter, options: filter.options)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
    }
}
