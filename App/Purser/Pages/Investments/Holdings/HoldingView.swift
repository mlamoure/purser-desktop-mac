import PurserKit
import SwiftUI

/// The page of a holding: quiet groups on the window's background, one under another.
struct HoldingView: View {
    struct Actions {
        let go: (Route) -> Void
        let perform: (CommandID) -> Void
        let canPerform: (CommandID) -> Bool
        let askAboutChart: (CommandID) -> Void
        let askForLots: (() -> Void)?
        let importLots: (() -> Void)?
        let whatIfISell: (() -> Void)?
        /// Makes a change in the window, one after another.
        let change: (@escaping @MainActor () async throws -> Void) async throws -> Void
    }

    @Bindable var model: HoldingPageModel
    let choices: InvestmentChoices
    let lists: HoldingLists
    let scroll: PageScroll
    let session: AppSession
    let actions: Actions

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if let words = model.emptyWords {
                    Text(words).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 200)
                } else if !model.hasRead {
                    Text("Loading holding…").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 200)
                } else {
                    summary
                    if model.showsPerformance { performance }
                    lots
                    vesting
                }
            }
            .frame(maxWidth: 1100, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }
        .remembers(scroll, hasRead: model.hasRead)
        .environment(\.values, session.values)
        .accessibilityIdentifier("holding")
    }

    // MARK: What it is

    private var summary: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(model.name ?? model.symbol).font(.title2.weight(.semibold))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let whatIf = actions.whatIfISell, model.canEstimateSale {
                    Button("What If I Sell…", action: whatIf)
                }
                if model.canEdit { edit }
            }
            let others = model.alsoHeldIn
            if !others.isEmpty {
                FlowLayout(spacing: 6, lineSpacing: 4) {
                    Text("Also held in").foregroundStyle(.secondary)
                    ForEach(others, id: \.account) { other in
                        Button(other.name) {
                            actions.go(.holding(account: other.account, symbol: model.symbol))
                        }
                        .buttonStyle(.link)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("holding.others")
            }
            ChartTiles(tiles: model.tiles)
                .modifier(ChangedFigures(change: model.figuresChange))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("holding.figures")
        }
    }

    /// The commands of Account › Holdings that apply to it now.
    private var edit: some View {
        Menu("Edit Position") {
            ForEach([CommandID.setQuantity, .recordBuy, .recordSplit, .closePosition], id: \.self) {
                command in
                Button(CommandTable.commands[command]?.title ?? "") { actions.perform(command) }
                    .disabled(!actions.canPerform(command))
            }
        }
        .fixedSize()
        .accessibilityIdentifier("holding.edit")
    }

    // MARK: How it did

    private var performance: some View {
        OverviewGroup(title: "Performance") {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    mode.pickerStyle(.segmented)
                    PeriodPicker(choices: choices, values: session.values)
                }
                HStack(spacing: 12) {
                    mode.pickerStyle(.menu)
                    PeriodPicker(choices: choices, values: session.values)
                }
            }
        } content: {
            if let words = model.performanceWords {
                if model.chart == nil, model.performanceTiles.isEmpty {
                    QuietLine(text: words)
                } else {
                    ProblemLine(problem: words, tryAgain: model.refresh)
                }
            } else if model.chart == nil {
                QuietLine(text: "Loading the holding's performance…")
            }
            if let chart = model.chart {
                VStack(alignment: .leading, spacing: 12) {
                    ChartTiles(tiles: model.performanceTiles)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("holding.performance")
                    ChartPlot(model: chart) { _ in }
                        .contextMenu {
                            Button("Ask About Selection…") {
                                actions.askAboutChart(.askAboutSelection)
                            }
                            Button("Have Agent Change…") {
                                actions.askAboutChart(.haveAgentChange)
                            }
                        }
                }
                .fadedWhenStale(model.performanceIsStale)
            }
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                if let paid = model.paidOut {
                    Text(paid).font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                compare
            }
        }
    }

    private var mode: some View {
        Picker("Chart", selection: $model.mode) {
            ForEach(HoldingChartMode.allCases, id: \.self) {
                Text($0.title(session.values)).tag($0)
            }
        }
        .labelsHidden()
        .controlSize(.small)
        .fixedSize()
        .accessibilityIdentifier("holding.mode")
    }

    @ViewBuilder private var compare: some View {
        let offered = model.benchmarkChoices
        if !offered.isEmpty {
            Menu("Compare With") {
                ForEach(offered, id: \.symbol) { choice in
                    Toggle(
                        choice.title,
                        isOn: Binding(
                            get: { choice.isOn }, set: { _ in model.toggleBenchmark(choice.symbol) }
                        ))
                }
            }
            .controlSize(.small)
            .fixedSize()
            .accessibilityIdentifier("holding.compare")
        }
    }

    // MARK: Lots

    private var lots: some View {
        OverviewGroup(title: "Lots") {
            if model.hasLots {
                Toggle("Show closed lots", isOn: $model.showsClosedLots)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .accessibilityIdentifier("holding.showClosed")
            }
            if model.hasRead, !model.isAccountClosed, session.person?.canWrite == true,
                let importLots = actions.importLots
            {
                Button("Import Lots…", action: importLots).controlSize(.small)
            }
        } content: {
            if !model.hasLots, model.lotsSubtitle == nil {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    QuietLine(text: "No lots yet.")
                    if let ask = actions.askForLots, session.agent.canAsk {
                        Button("Ask \(session.agent.name)…", action: ask).controlSize(.small)
                    }
                }
            }
            if let subtitle = model.lotsSubtitle { QuietLine(text: subtitle) }
            if let problem = model.lotsProblem {
                ProblemLine(problem: problem, tryAgain: model.refresh)
            }
            WideTable(
                table: lists.lots, rows: model.lotRows,
                titles: [.benchmark: model.lotBenchmark]
            )
            .fadedWhenStale(model.lotsAreStale)
            if !model.lotRows.isEmpty {
                Text(
                    "Total return is your cost grown with price and dividends since you bought, a "
                        + "yearly rate once a lot is a year old."
                )
                .font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            if let over = model.overCount {
                Label(over, systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("holding.overCount")
            }
            closedLots
            realized
        }
    }

    @ViewBuilder private var closedLots: some View {
        let rows = model.closedLotRows
        if !rows.isEmpty {
            Text("Closed lots from your broker").fontWeight(.semibold)
                .padding(.top, 6)
                .accessibilityAddTraits(.isHeader)
            WideTable(table: lists.closed, rows: rows)
        }
    }

    @ViewBuilder private var realized: some View {
        if let problem = model.realizedProblem {
            ProblemLine(problem: problem, tryAgain: model.refresh)
        }
        if let gains = model.realizedGains {
            VStack(alignment: .leading, spacing: 6) {
                Text(gains.title).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                ChartTiles(tiles: gains.tiles)
                Text(gains.note).font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(.top, 6)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("holding.realized")
        }
    }

    // MARK: Vesting

    @ViewBuilder private var vesting: some View {
        if model.vesting != nil || model.vestingProblem != nil {
            OverviewGroup(title: "Vesting") {
            } content: {
                if let problem = model.vestingProblem {
                    ProblemLine(problem: problem, tryAgain: model.refresh)
                }
                if let vesting = model.vesting {
                    QuietLine(text: vesting.subtitle)
                    ChartTiles(tiles: vesting.tiles)
                    ForEach(vesting.awards) { award in
                        AwardView(
                            award: award, table: lists.schedule(of: award),
                            canRename: session.person?.canWrite == true,
                            isOpen: lists.openSchedules.contains(award.id),
                            onOpen: { isOpen in
                                if isOpen {
                                    lists.openSchedules.insert(award.id)
                                } else {
                                    lists.openSchedules.remove(award.id)
                                }
                            }
                        ) { name in
                            try await actions.change {
                                try await model.rename(award: award.id, to: name)
                            }
                        }
                    }
                }
            }
        }
    }
}

/// A table that is as tall as its rows, and moves sideways where the window is narrower than it.
private struct WideTable<Column: RawRepresentable<String> & Hashable & Sendable>: View {
    let table: TableController<FiguresRow<Column>>
    let rows: [FiguresRow<Column>]
    /// The headings that say what was read.
    var titles: [Column: String] = [:]
    @State private var room: CGFloat = 0
    @State private var needed: CGFloat = 0

    /// The table reaches this far past the words around it.
    private static var overhang: CGFloat { 10 }

    var body: some View {
        ScrollView(.horizontal) {
            GroupTable(table: table, rows: rows) {}
                .padding(.horizontal, Self.overhang)
                .frame(width: max(room, needed))
        }
        .onChange(of: rows, initial: true) { fit() }
        .onChange(of: titles) { fit() }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            room = $0
        }
        .padding(.horizontal, -Self.overhang)
    }

    private func fit() {
        needed = HoldingLists.fit(table, to: rows, titles: titles)
    }
}

/// An award: its name, how much of it has come, and its schedule, folded.
private struct AwardView: View {
    let award: Vesting.Award
    let table: HoldingLists.Vests
    let canRename: Bool
    @State var isOpen: Bool
    /// The window remembers it.
    let onOpen: (Bool) -> Void
    let rename: @MainActor (String) async throws -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            NameEditor(
                name: award.plan ?? "", title: award.title, namedBy: award.namedBy, what: "award",
                canRename: canRename, rename: rename)
            Text(award.detail).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let progress = award.progress { Text(progress).monospacedDigit() }
            if !award.rows.isEmpty {
                DisclosureGroup(isExpanded: $isOpen) {
                    WideTable(table: table, rows: award.rows)
                } label: {
                    Text("Schedule")
                }
                .accessibilityIdentifier("holding.schedule")
                .onChange(of: isOpen) { onOpen(isOpen) }
            }
        }
        .padding(.top, 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(award.title)
    }
}

/// A name that is edited where it stands. An empty one clears it.
struct NameEditor: View {
    let name: String
    let title: String
    let namedBy: String?
    let what: String
    let canRename: Bool
    let rename: @MainActor (String) async throws -> Void

    @State private var typed = ""
    @State private var isEditing = false
    @State private var isSaving = false
    @State private var problem: String?
    @FocusState private var isFocused: Bool

    /// The longest name the server keeps.
    private static let most = 200

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if isEditing {
                HStack(spacing: 8) {
                    TextField("Name", text: $typed)
                        .labelsHidden()
                        .frame(maxWidth: 260)
                        .focused($isFocused)
                        .onSubmit(save)
                        .onExitCommand { isEditing = false }
                        .onChange(of: typed) {
                            if typed.count > Self.most { typed = String(typed.prefix(Self.most)) }
                        }
                        .accessibilityLabel("Name of this \(what)")
                        .accessibilityIdentifier("name.field")
                    Button("Save", action: save)
                    Button("Cancel") { isEditing = false }
                }
                .disabled(isSaving)
                .controlSize(.small)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title).fontWeight(.semibold).textSelection(.enabled)
                    if canRename {
                        Button("Rename") {
                            typed = name
                            problem = nil
                            isEditing = true
                            isFocused = true
                        }
                        .buttonStyle(.link)
                        .accessibilityLabel("Rename \(title)")
                    }
                }
            }
            if let problem { ProblemText(problem) }
            if let namedBy {
                Text(namedBy).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        problem = nil
        Task {
            do {
                try await rename(typed)
                isEditing = false
            } catch { problem = ErrorWords(error).sentence }
            isSaving = false
        }
    }
}

/// Tints figures that changed a moment ago and says under them what they were. The words stand in
/// the space before the next group, so nothing on the page moves.
private struct ChangedFigures: ViewModifier {
    let change: String?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottomLeading) {
                if let change {
                    Text(change)
                        .font(.subheadline).monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                        .accessibilityIdentifier("holding.change")
                        // No height of its own at the lower edge: it hangs below the figures.
                        .frame(height: 0, alignment: .top)
                        .offset(y: 2)
                }
            }
            .background {
                if change != nil {
                    RoundedRectangle(cornerRadius: 5).fill(Color.accentColor.opacity(0.25))
                        .padding(EdgeInsets(top: -4, leading: -6, bottom: -20, trailing: -6))
                }
            }
    }
}
