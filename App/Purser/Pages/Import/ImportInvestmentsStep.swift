import AppKit
import PurserKit
import SwiftUI

/// The Investments step of a Quicken file: where its investment accounts go, and a symbol for each
/// security that has none.
struct ImportInvestmentsStep: View {
    let flow: ImportFlow
    let investments: ImportInvestmentsTable

    var body: some View {
        let rows = flow.investmentRows
        ImportScroll {
            Text(flow.investmentsSummary).fixedSize(horizontal: false, vertical: true)
            if !flow.isAdministrator {
                Label(ImportWords.adminHoldings, systemImage: "info.circle")
                    .fixedSize(horizontal: false, vertical: true)
            }
            ImportList(table: investments.table, rows: rows)
            ForEach(rows.filter { !$0.notes.isEmpty }) { row in
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.id).fontWeight(.semibold)
                    ForEach(row.notes, id: \.self) { note in
                        Label {
                            Text(note.text).fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(
                                systemName: note.isWarning
                                    ? "exclamationmark.triangle" : "info.circle"
                            )
                            .foregroundStyle(note.isWarning ? .readableOrange : .secondary)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if !flow.securities.isEmpty { securities }
        }
        .disabled(flow.isLocked)
    }

    private var securities: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Securities with no ticker").font(.headline).accessibilityAddTraits(.isHeader)
            Text(
                "Give each a symbol to record it under. Tick “I'll enter its prices” for one no "
                    + "price service knows (a plan's own fund): Purser then never asks for its "
                    + "prices."
            )
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                ForEach(flow.securities, id: \.self) { security in
                    ImportSymbolRow(flow: flow, security: security)
                }
            }
        }
    }
}

private struct ImportSymbolRow: View {
    let flow: ImportFlow
    let security: String

    var body: some View {
        let symbol = flow.request.symbol(of: security)
        GridRow {
            Text(security).fixedSize(horizontal: false, vertical: true)
            TextField(
                "Symbol for \(security)",
                text: Binding {
                    symbol
                } set: { text in
                    flow.change { $0.setSymbol(text, of: security) }
                }, prompt: Text("Symbol")
            )
            .labelsHidden()
            .accessibilityLabel("Symbol for \(security)")
            .frame(width: 120)
            Toggle(
                "I'll enter its prices",
                isOn: Binding {
                    flow.request.entersPrices(of: security)
                } set: { enters in
                    flow.change { $0.setEntersPrices(enters, of: security) }
                }
            )
            .disabled(symbol.trimmingCharacters(in: .whitespaces).isEmpty)
            .accessibilityHint(security)
        }
    }
}

@MainActor
final class ImportInvestmentsTable {
    let table: TableController<ImportInvestmentRow>

    init(flow: ImportFlow, defaults: UserDefaults) {
        let cells = ImportTargetCells()
        typealias Row = ImportInvestmentRow
        var name = TableColumn<Row>("account", "Quicken account") {
            CellContent($0.id, secondary: $0.kind, help: "\($0.id)\n\($0.kind)")
        }
        name.width = 150
        name.leastWidth = 126
        var target = TableColumn<Row>("target", "Into Purser account") {
            CellContent(view: cells.cell(for: $0, in: flow))
        }
        target.width = 220
        target.leastWidth = 180
        var across = TableColumn<Row>("across", "What comes across") {
            // The securities, and under them their changes and the cash.
            let parts = $0.comesAcross.split(separator: ", ", maxSplits: 1).map(String.init)
            return CellContent(
                parts.first ?? "", secondary: parts.count > 1 ? parts[1] : nil,
                help: $0.comesAcross)
        }
        across.width = 206
        across.leastWidth = 204
        table = TableController(
            name: "import.investments", columns: [name, target, across], fitted: true,
            defaults: defaults)
        table.table.allowsMultipleSelection = false
        table.table.setAccessibilityLabel("Investment accounts")
        table.linesPerRow = 2
        table.spoken = { row in
            let chosen = row.choices.first { $0.choice == row.chosen }?.title ?? "Leave Out"
            return [row.id, row.kind, "into \(chosen)", row.outcome, row.comesAcross]
                .filter { !$0.isEmpty }.joined(separator: ", ")
        }
        table.onPreview = { cells.open($0) }
        table.onOpen = {
            guard NSApp.currentEvent?.type == .keyDown else { return cells.open($0) }
            flow.canContinue ? flow.goOn() : NSSound.beep()
        }
    }
}
