import AppKit
import PurserKit
import SwiftUI

/// What If I Sell: a holding, how many shares and which, and what the sale would bring. Nothing is
/// recorded, so there is nothing to confirm: the answer follows what is typed.
struct SellSheet: View {
    @State var model: SellEstimateModel
    /// Begins a question to the agent about the estimate, once the sheet is gone.
    let ask: (AgentAnchor) -> Void
    /// Opens Import Lots over the sheet. Nil for somebody who may not write.
    var importLots: ((SellEstimateModel.Holding, NSWindow) -> Void)?
    @Environment(\.sheet) private var sheet

    static func open(
        scope: InvestmentScope, account: String? = nil, symbol: String? = nil,
        session: AppSession, in window: NSWindow
    ) {
        guard
            let model = SellEstimateModel(
                scope: scope, account: account, symbol: symbol, session: session)
        else { return }
        model.start()
        // An import reads everything again, the holdings here too.
        let importLots = { (holding: SellEstimateModel.Holding, sheet: NSWindow) in
            LotImportSheet.open(
                account: holding.account, symbol: holding.symbol, session: session, in: sheet)
        }
        SellSheet(
            model: model,
            ask: { [weak window] anchor in
                (window?.windowController as? MainWindowController)?.agentPane?.askAbout(anchor)
            }, importLots: session.person?.canWrite == true ? importLots : nil
        )
        .environment(\.values, session.values)
        .environment(\.tableDefaults, session.preferences)
        .environment(\.agentName, session.agent.canAsk ? session.agent.name : nil)
        .present(in: window) { model.stop() }
        .contentView?.setAccessibilityLabel("What If I Sell")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("What If I Sell").font(.headline).accessibilityAddTraits(.isHeader)
                .sheetName("What If I Sell")
            if let empty = model.emptyWords {
                QuietLine(text: empty)
            } else {
                Form { fields }.formStyle(.columns)
            }
            ForEach(model.problems, id: \.self) { ProblemText($0) }
            if !model.tiles.isEmpty { answer }
            Text(SellEstimateModel.note).font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                HelpButton(topic: .investments)
                AskButton(anchor: model.anchor) { anchor in
                    sheet?.close()
                    ask(anchor)
                }
                Spacer()
                // Escape, and not Return, which ends the typing of a number of shares.
                Button("Done") { sheet?.close() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("sell.done")
            }
        }
        .padding(20)
        .frame(width: 560)
        .onChange(of: model.summary) { _, summary in
            if let summary { AccessibilityNotification.Announcement(summary).post() }
        }
    }

    // MARK: What is asked

    @ViewBuilder private var fields: some View {
        LabeledContent("Holding") {
            VStack(alignment: .leading, spacing: 3) {
                HoldingComboView(model: model).frame(width: 300)
                    // A combo box reports a baseline above its text's, which lifts its label.
                    .alignmentGuide(.firstTextBaseline) { field in
                        (field.height + NSFont.systemFont(ofSize: NSFont.systemFontSize).capHeight)
                            / 2
                    }
                if let holding = model.holding, let reason = holding.reason {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(reason).font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("sell.reason")
                        if let importLots {
                            Button("Import Lots…") {
                                if let window = sheet?.window { importLots(holding, window) }
                            }
                            .controlSize(.small)
                            .accessibilityIdentifier("sell.importLots")
                        }
                    }
                }
            }
        }
        LabeledContent("Shares") {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    TextField("Shares", text: $model.shares)
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .frame(width: 130)
                        .accessibilityIdentifier("sell.shares")
                    ReadingText(model.reading(model.shares))
                }
                if model.isWrong(model.shares) { ProblemText("Type a number of shares.") }
            }
        }
        .disabled(!model.canEstimate)
        LabeledContent("Which shares") {
            Picker("Which shares", selection: $model.way) {
                ForEach(SellWay.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier("sell.way")
        }
        .disabled(!model.canEstimate)
        if model.way == .choose {
            if let problem = model.lotsProblem { ProblemText(problem) }
            LabeledContent("Lots") { lots }
        }
    }

    private var lots: some View {
        ScrollView {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 6) {
                GridRow {
                    Text("Bought")
                    Text("Shares left").gridColumnAlignment(.trailing)
                    Text("Shares").gridColumnAlignment(.trailing)
                }
                .font(.subheadline).foregroundStyle(.secondary)
                .accessibilityHidden(true)
                ForEach(model.lots) { lot in
                    GridRow {
                        Text(lot.title).fixedSize(horizontal: false, vertical: true)
                        Text(lot.left).monospacedDigit()
                        VStack(alignment: .trailing, spacing: 2) {
                            let typed = Binding {
                                model.fromLots[lot.id] ?? ""
                            } set: {
                                model.take($0, from: lot.id)
                            }
                            TextField(
                                "Shares from \(lot.title), \(lot.left) left", text: typed,
                                prompt: Text("0")
                            )
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .frame(width: 90)
                            ReadingText(model.reading(typed.wrappedValue))
                            if model.isWrong(typed.wrappedValue) {
                                ProblemText("Type a number of shares.")
                            }
                        }
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 400, height: min(lotsHeight, 190))
        .overlay {
            RoundedRectangle(cornerRadius: 5).strokeBorder(Color(nsColor: .separatorColor))
        }
        // Its label stands beside the headings.
        .alignmentGuide(.firstTextBaseline) { _ in 21 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Choose Lots")
        .accessibilityIdentifier("sell.lots")
    }

    /// A lot with shares typed for it has a second line, for what was read.
    private var lotsHeight: CGFloat {
        let typed = model.lots.count { model.fromLots[$0.id] != nil }
        return CGFloat(model.lots.count) * 30 + CGFloat(typed) * 16 + 46
    }

    // MARK: The answer

    private var answer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            ChartTiles(tiles: model.tiles)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("sell.figures")
            LotsUsedTable(rows: model.rows)
            ForEach(model.notes, id: \.self) { note in
                Text(note).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .fadedWhenStale(model.isStale)
    }
}

extension EnvironmentValues {
    /// What the household's agent is called. Nil where there is none to ask.
    @Entry fileprivate var agentName: String?
}

/// Asks the agent about what the sheet shows, once there is an answer to ask about.
private struct AskButton: View {
    let anchor: AgentAnchor?
    let ask: (AgentAnchor) -> Void
    @Environment(\.agentName) private var name

    var body: some View {
        if let name {
            Button("Ask \(name)…") { if let anchor { ask(anchor) } }
                .disabled(anchor == nil)
        }
    }
}

/// The holdings of the taxable accounts, to choose from or to type the symbol of.
private struct HoldingComboView: NSViewRepresentable {
    let model: SellEstimateModel

    func makeNSView(context: Context) -> HoldingCombo {
        let field = HoldingCombo()
        field.setAccessibilityLabel("Holding")
        field.setAccessibilityIdentifier("sell.holding")
        return field
    }

    func updateNSView(_ field: HoldingCombo, context: Context) {
        field.onChoose = { [model] in model.choose($0) }
        field.show(model.holdings, chosen: model.holding)
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize, nsView: HoldingCombo, context: Context
    ) -> CGSize? {
        CGSize(width: proposal.width ?? 300, height: nsView.intrinsicContentSize.height)
    }
}

final class HoldingCombo: NSComboBox {
    var onChoose: (SellEstimateModel.Holding) -> Void = { _ in }
    private var holdings: [SellEstimateModel.Holding] = []
    private var chosen: SellEstimateModel.Holding?
    private var selection: (any NSObjectProtocol)?

    init() {
        super.init(frame: .zero)
        completes = true
        numberOfVisibleItems = 10
        usesSingleLineMode = true
        cell?.isScrollable = true
        selection = NotificationCenter.default.addObserver(
            forName: NSComboBox.selectionDidChangeNotification, object: self, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.picked() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    isolated deinit { selection.map(NotificationCenter.default.removeObserver) }

    func show(
        _ new: [SellEstimateModel.Holding], chosen: SellEstimateModel.Holding?
    ) {
        if new != holdings {
            holdings = new
            removeAllItems()
            addItems(withObjectValues: new.map(\.title))
        }
        // What is being typed is left alone until it is a choice.
        if self.chosen != chosen || (currentEditor() == nil && stringValue != chosen?.title) {
            self.chosen = chosen
            stringValue = chosen?.title ?? ""
        }
    }

    private func picked() {
        guard holdings.indices.contains(indexOfSelectedItem) else { return }
        take(holdings[indexOfSelectedItem])
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        let typed = stringValue.trimmingCharacters(in: .whitespaces)
        guard typed != chosen?.title else { return }
        let found =
            holdings.first { $0.title.localizedCaseInsensitiveCompare(typed) == .orderedSame }
            ?? holdings.first { $0.symbol.localizedCaseInsensitiveCompare(typed) == .orderedSame }
        if let found { return take(found) }
        NSSound.beep()
        stringValue = chosen?.title ?? ""
    }

    private func take(_ holding: SellEstimateModel.Holding) {
        stringValue = holding.title
        guard holding != chosen else { return }
        chosen = holding
        onChoose(holding)
    }
}
