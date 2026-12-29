import PurserKit
import SwiftUI

/// 1M to All and Custom, as small segments, and the two days where they are the person's own.
struct PeriodControl: View {
    let accounts: InvestmentAccounts
    /// The days the figures are of, which the fields start with.
    let first: LedgerDay?
    let last: LedgerDay?
    let session: AppSession

    var body: some View {
        FlowLayout(spacing: 12, lineSpacing: 8) {
            Picker("Period", selection: Bindable(accounts).span) {
                ForEach(InvestmentPeriod.allCases, id: \.self) {
                    Text($0.label(session.values)).tag(InvestmentAccounts.Span.period($0))
                }
                Text("Custom").tag(InvestmentAccounts.Span.custom)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
            .accessibilityIdentifier("investments.period")
            if accounts.showsDays, let today = session.today, let last, let first {
                HStack(spacing: 6) {
                    if accounts.span == .custom {
                        field(
                            "From", id: "from", day: first, from: nil, to: min(last, today), today
                        ) { accounts.choices.start = $0 }
                        Text("to").foregroundStyle(.secondary).accessibilityHidden(true)
                    } else {
                        Text("Up to").foregroundStyle(.secondary).accessibilityHidden(true)
                    }
                    field("To", id: "to", day: last, from: accounts.choices.start, to: today, today)
                    {
                        accounts.choices.choose($0, today: today)
                    }
                    if accounts.choices.asOf != nil {
                        Button("Today") { accounts.choices.asOf = nil }
                    }
                }
                .fixedSize()
            }
        }
        .controlSize(.small)
    }

    private func field(
        _ label: String, id: String, day: LedgerDay, from: LedgerDay?, to: LedgerDay,
        _ today: LedgerDay, choose: @escaping (LedgerDay) -> Void
    ) -> some View {
        DateFieldView(
            value: Binding {
                day
            } set: {
                // A day out of bounds is not asked for: the field says why.
                if $0 <= to, $0 >= from ?? $0, $0 != day { choose($0) }
            }, today: today, earliest: from, latest: to
        )
        .environment(\.formField, FormFieldName(id: id, label: label))
        .accessibilityIdentifier("investments.\(id)")
    }
}
