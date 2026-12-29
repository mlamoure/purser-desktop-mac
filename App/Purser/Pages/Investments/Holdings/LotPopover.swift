import PurserKit
import SwiftUI

/// A lot in full: its figures, how it opened and what was sold from it.
struct LotPopover: View {
    let lot: LotModel
    let openSale: (String) -> Void
    let void: (LotModel.Event) -> Void
    let change: (@escaping @MainActor () async throws -> Void) async throws -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(lot.title).font(.title3.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    if let subtitle = lot.subtitle {
                        Text(subtitle).foregroundStyle(.secondary)
                    }
                }
                if let problem = lot.problem { ProblemText(problem) }
                if lot.hasRead { details }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 400)
        .frame(minHeight: 120, maxHeight: 480)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
        .accessibilityIdentifier("holding.lot")
    }

    @ViewBuilder private var details: some View {
        NameEditor(
            name: lot.plan, title: lot.plan.isEmpty ? "No plan name" : lot.plan,
            namedBy: lot.namedBy, what: "lot", canRename: lot.canRename
        ) { name in try await change { try await lot.rename(to: name) } }
        LazyVGrid(
            columns: [
                GridItem(.flexible(), alignment: .topLeading),
                GridItem(.flexible(), alignment: .topLeading),
            ],
            alignment: .leading, spacing: 10
        ) {
            ForEach(lot.tiles, id: \.label) { tile in
                VStack(alignment: .leading, spacing: 1) {
                    Text(tile.label).font(.subheadline).foregroundStyle(.secondary)
                    Text(tile.value).fontWeight(.semibold).foregroundStyle(tile.tone.wordColor)
                    if let detail = tile.detail {
                        Text(detail).font(.subheadline).foregroundStyle(tile.detailTone.wordColor)
                    }
                }
                .monospacedDigit()
                .readAsOneText()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Figures")
        heading("How it opened")
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 4) {
            ForEach(lot.facts, id: \.label) { fact in
                GridRow {
                    Text(fact.label).foregroundStyle(.secondary)
                    Text(fact.value).monospacedDigit()
                        .gridColumnAlignment(.trailing)
                        .accessibilityLabel(fact.spoken ?? fact.value)
                }
                .readAsOneText()
            }
        }
        heading("History")
        ForEach(lot.history) { event in
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title)
                ForEach(event.lines, id: \.self) { Text($0).foregroundStyle(.secondary) }
                HStack(spacing: 12) {
                    if let sale = event.transaction {
                        Button("Open Sale in Register") {
                            dismiss()
                            openSale(sale)
                        }
                    }
                    if event.canVoid {
                        Button("Void…") {
                            dismiss()
                            void(event)
                        }
                    }
                }
                .buttonStyle(.link)
            }
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
        }
        Text(LotModel.source).font(.subheadline).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func heading(_ words: String) -> some View {
        Text(words).font(.headline).accessibilityAddTraits(.isHeader)
    }
}
