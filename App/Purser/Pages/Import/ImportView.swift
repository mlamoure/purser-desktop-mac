import AppKit
import PurserKit
import SwiftUI

/// What the window does for its views. They ask for an action when it is pressed: a view that keeps
/// one from before the window set it would do nothing.
@MainActor @Observable
final class ImportScreen {
    let flow: ImportFlow
    /// A file is held over the window.
    var isDropTarget = false
    @ObservationIgnored var chooseFile: () -> Void = {}
    @ObservationIgnored var pasteText: () -> Void = {}
    @ObservationIgnored var importAnother: () -> Void = {}
    @ObservationIgnored var importNow: () -> Void = {}
    @ObservationIgnored var close: () -> Void = {}
    @ObservationIgnored var open: (Route) -> Void = { _ in }
    @ObservationIgnored var openSettings: (String) -> Void = { _ in }
    @ObservationIgnored private let defaults: UserDefaults

    init(flow: ImportFlow, defaults: UserDefaults) {
        self.flow = flow
        self.defaults = defaults
    }

    // The tables belong to a file: another one has its own columns and rows.
    @ObservationIgnored private var tablesOf: ImportSource?
    @ObservationIgnored private var madeAccounts: ImportAccountsTable?
    @ObservationIgnored private var madeCategories: ImportCategoriesTable?
    @ObservationIgnored private var madeInvestments: ImportInvestmentsTable?

    private func forgetOtherFile() {
        guard tablesOf != flow.source else { return }
        tablesOf = flow.source
        madeAccounts = nil
        madeCategories = nil
        madeInvestments = nil
    }

    var accounts: ImportAccountsTable {
        forgetOtherFile()
        let table = madeAccounts ?? ImportAccountsTable(flow: flow, defaults: defaults)
        madeAccounts = table
        return table
    }

    var categories: ImportCategoriesTable {
        forgetOtherFile()
        let table = madeCategories ?? ImportCategoriesTable(flow: flow, defaults: defaults)
        madeCategories = table
        return table
    }

    var investments: ImportInvestmentsTable {
        forgetOtherFile()
        let table = madeInvestments ?? ImportInvestmentsTable(flow: flow, defaults: defaults)
        madeInvestments = table
        return table
    }

    @ObservationIgnored lazy var counts = TableController<ImportReview.AccountLine>.importAccounts(
        "import.review", label: "Per account", first: "Account",
        numbers: ["Rows", "Already in Purser", "Left to feed", "Expected"], defaults: defaults)

    @ObservationIgnored lazy var results = ImportResultTables(defaults: defaults) { [weak self] in
        self?.open(.account($0, transaction: nil))
    }

    /// Nothing of a file stays in a table once the window has closed.
    func forget() {
        tablesOf = nil
        madeAccounts = nil
        madeCategories = nil
        madeInvestments = nil
        counts.setRows([])
        results.checks.setRows([])
        results.accounts.setRows([])
        results.landed.setRows([])
    }

    func open(_ place: ImportReport.Next.Place) {
        switch place {
        case .attention: open(.attention)
        case .connections: openSettings("connections")
        case .investments: open(.investments)
        }
    }
}

/// The Import window: its steps at the left, the step in the middle, Go Back and Continue at the
/// foot.
struct ImportView: View {
    let screen: ImportScreen

    private var flow: ImportFlow { screen.flow }

    var body: some View {
        HStack(spacing: 0) {
            ImportRail(flow: flow).frame(width: 168)
            Divider()
            VStack(spacing: 0) {
                if flow.source != nil {
                    ImportHeader(flow: flow)
                    Divider()
                }
                step.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                if hasFoot {
                    Divider()
                    ImportFoot(screen: screen)
                }
            }
        }
        .environment(\.values, flow.values)
        .environment(\.tableDefaults, .standard)
    }

    /// Before a file is chosen the step's own buttons are all there is.
    private var hasFoot: Bool { flow.source != nil || flow.problem != nil }

    @ViewBuilder private var step: some View {
        if let outcome = flow.outcome {
            ImportResultStep(
                outcome: outcome, tables: screen.results, open: { screen.open($0) },
                openAccount: { screen.open(.account($0, transaction: nil)) })
        } else if flow.isImporting {
            ImportWait(
                title: "Sending the file and importing "
                    + flow.values.count(flow.countedTransactions, "transaction") + "…",
                text: "A large file takes a few minutes. Keep this window open; if the connection "
                    + "drops, the import still finishes."
            )
            .padding(20)
        } else {
            switch flow.step {
            case .file:
                ImportFileStep(
                    flow: flow, isDropTarget: screen.isDropTarget, choose: { screen.chooseFile() },
                    paste: { screen.pasteText() })
            case .accounts:
                choices { ImportAccountsStep(flow: flow, accounts: screen.accounts) }
            case .categories:
                choices { ImportCategoriesStep(flow: flow, categories: screen.categories) }
            case .investments:
                choices { ImportInvestmentsStep(flow: flow, investments: screen.investments) }
            case .review: ImportReviewStep(flow: flow, accounts: screen.counts)
            }
        }
    }

    /// A step of choices, with what the server says against them above it.
    private func choices(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if let sentence = flow.choiceRefusal {
                    ImportNotice(
                        tone: .failure, title: "Purser refused this choice",
                        text: "\(sentence) Change it to go on.")
                } else if let failure = flow.countFailure {
                    ImportNotice(
                        tone: .failure, title: "Purser could not count this",
                        text: failure.sentence, detail: failure.details
                    ) {
                        Button("Try Again") { flow.countAgain() }
                    }
                }
            }
            .padding([.horizontal, .top], 20)
            content()
        }
    }
}

/// The steps, where the person is, and how many decisions each has.
private struct ImportRail: View {
    let flow: ImportFlow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(flow.steps) { row($0) }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 20)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Import steps")
    }

    private func row(_ step: ImportStep) -> some View {
        let isDone = flow.outcome != nil || step.rawValue < flow.step.rawValue
        let isCurrent = flow.outcome == nil && step == flow.step
        let left = isDone ? 0 : flow.left(in: step)
        return StepRow(
            title: step.title, place: isDone ? .done : isCurrent ? .current : .ahead,
            detail: left > 0 ? "\(flow.values.number(left)) to decide" : nil,
            spokenDetail: left > 0 ? "\(left) to decide" : nil)
    }
}

/// The file: its name, what is in it, and how its dates are read.
private struct ImportHeader: View {
    let flow: ImportFlow

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(flow.source?.name ?? "").fontWeight(.semibold).lineLimit(1)
                    .truncationMode(.middle).help(flow.source?.name ?? "")
                Text(flow.fileDetail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            if !flow.isQuicken, flow.base != nil, flow.outcome == nil {
                Picker(
                    "Dates read as",
                    selection: Binding {
                        flow.dateOrder
                    } set: {
                        flow.readDates(as: $0)
                    }
                ) {
                    Text("MM/DD/YYYY").tag("mdy")
                    Text("DD/MM/YYYY").tag("dmy")
                }
                .accessibilityLabel("Dates read as")
                .fixedSize()
                .disabled(flow.isLocked || flow.isReading)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }
}

/// The buttons that go from step to step, and why one waits.
private struct ImportFoot: View {
    let screen: ImportScreen
    /// Review, or a new count on it, has been there long enough to be read.
    @State private var isReadable = false

    private var flow: ImportFlow { screen.flow }

    var body: some View {
        HStack(spacing: 10) {
            if flow.isCounting { ProgressView().controlSize(.small).accessibilityHidden(true) }
            if let words {
                Text(words).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            buttons
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .task(id: flow.canImport) {
            isReadable = false
            guard flow.canImport else { return }
            try? await Task.sleep(for: .seconds(NSEvent.doubleClickInterval))
            if !Task.isCancelled { isReadable = true }
        }
    }

    private var isFileOver: Bool { flow.outcome != nil }

    private var words: String? {
        if isFileOver || flow.isImporting || flow.isLocked { return nil }
        if flow.step != .review {
            return flow.isCounting && flow.source?.kind == .quicken
                ? "Counting what the import will do…" : flow.waitsFor
        }
        if flow.waitsForAnotherImport {
            return "The import from a window you closed is still running."
        }
        if flow.isNothingNew { return nil }
        if flow.isCounting { return "Counting your change…" }
        if flow.isStale { return "Your change needs a fresh count before the import." }
        return "One step: if anything fails, nothing is imported."
    }

    @ViewBuilder private var buttons: some View {
        if isFileOver {
            Button("Import Another File…") { screen.importAnother() }
            Button("Done") { screen.close() }.keyboardShortcut(.defaultAction)
        } else if flow.step == .file {
            if !flow.isReading {
                if flow.problem != nil {
                    Button("Choose Another File…") { screen.chooseFile() }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Choose Another File…") { screen.chooseFile() }
                }
            }
        } else {
            Button("Go Back") { flow.goBack() }.disabled(!flow.canGoBack)
            if flow.step != .review {
                Button("Continue") { flow.goOn() }.keyboardShortcut(.defaultAction)
                    .disabled(!flow.canContinue)
            } else if flow.isNothingNew {
                Button("Choose Another File…") { screen.chooseFile() }
                Button("Done") { screen.close() }.keyboardShortcut(.defaultAction)
            } else if (flow.isStale || flow.importRefusal != nil) && !flow.isLocked {
                Button("Count Again") { flow.countAgain() }.keyboardShortcut(.defaultAction)
                    .disabled(flow.isCounting)
            } else {
                // Continue and Count Again stood in this place a moment ago. An import cannot be
                // undone, so it is not the default button, and the second press or click that was
                // meant for those does nothing.
                Button(flow.review?.button ?? "Import") {
                    let event = NSApp.currentEvent
                    if event?.type == .keyDown, event?.isARepeat == true { return }
                    screen.importNow()
                }
                .keyboardShortcut(.return, modifiers: .command)
                .help("Press ⌘Return to import")
                .disabled(!flow.canImport || !isReadable)
            }
        }
    }
}
