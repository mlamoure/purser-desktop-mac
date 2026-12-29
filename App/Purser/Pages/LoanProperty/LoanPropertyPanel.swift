import AppKit
import PurserKit
import SwiftUI

/// A loan's or a property's own part of its page: what it is, above the chart, and its figures
/// under it. No other account shows it.
@MainActor @Observable final class LoanPropertyPanel {
    let page: AccountPageModel
    let layout: AccountPageLayout
    let session: AppSession
    private(set) var loan: LoanModel?
    private(set) var property: PropertyModel?
    @ObservationIgnored private weak var owner: AccountPage?

    init?(_ owner: AccountPage) {
        guard let model = owner.model else { return nil }
        page = model
        layout = owner.layout
        session = owner.session
        self.owner = owner
    }

    /// The two parts of the page's header that are its.
    var parts: AccountPanel {
        AccountPanel(
            lines: AnyView(LoanPropertyLines(panel: self)),
            figures: AnyView(LoanPropertyFigures(panel: self)), reporting: self)
    }

    /// Reads what the account's type has, once that is known.
    func start(_ type: String?) {
        switch type {
        case "loan" where loan == nil:
            loan = LoanModel(account: page.id, session: session)
            loan?.start()
        case "property" where property == nil:
            property = PropertyModel(account: page.id, session: session)
            property?.start()
        default: break
        }
    }

    func pause(_ isPaused: Bool) {
        if isPaused {
            loan?.pauseReading()
            property?.pauseReading()
        } else {
            loan?.resumeReading()
            property?.resumeReading()
        }
    }

    var commands: LoanPropertyCommands {
        LoanPropertyCommands(session: session, window: window, account: page.id)
    }
    var window: NSWindow? { owner?.viewIfLoaded?.window }

    func go(_ route: Route) { owner?.context.navigator.go(route) }
    func openMonth(of day: LedgerDay) { owner?.openMonth(of: day) }
}

extension AccountPage {
    /// The month of a past day of the payoff, in the register.
    func openMonth(of day: LedgerDay) {
        // The month replaces what was searched, so the field must say so.
        if model?.filters.search.isEmpty == false { context.navigator.search(for: "") }
        model?.showMonth(of: day)
    }
}

/// Above the chart.
private struct LoanPropertyLines: View {
    let panel: LoanPropertyPanel

    var body: some View {
        // One view for as long as the page is there: what it holds comes and goes with the reads.
        VStack(alignment: .leading, spacing: 0) {
            if let loan = panel.loan {
                LoanLines(loan: loan, panel: panel)
            } else if let property = panel.property {
                PropertyLines(model: property, panel: panel)
            }
        }
        .onChange(of: panel.page.account?.type, initial: true) { panel.start($1) }
        .onChange(of: panel.loan?.replacesBalanceChart ?? false, initial: true) {
            panel.layout.hasOwnChart = $1
        }
        .onAppear { panel.pause(false) }
        .onDisappear { panel.pause(true) }
    }
}

/// Under it.
private struct LoanPropertyFigures: View {
    let panel: LoanPropertyPanel

    var body: some View {
        if let loan = panel.loan {
            if loan.terms != nil { PayoffView(loan: loan, panel: panel) }
        } else if let property = panel.property {
            EquityView(model: property, panel: panel)
            SecuredLoansView(model: property, panel: panel)
        }
    }
}

/// The page's own commands as buttons, as the web has them; each is in the menu bar too.
struct PanelButtons: View {
    let panel: LoanPropertyPanel
    let commands: [CommandID]
    /// Where a button says more than its menu item.
    var titles: [CommandID: String] = [:]

    var body: some View {
        let shown = commands.filter(panel.commands.canPerform)
        if !shown.isEmpty {
            FlowLayout(spacing: 8, lineSpacing: 6) {
                ForEach(shown, id: \.self) { command in
                    Button(titles[command] ?? CommandTable.commands[command]?.title ?? "") {
                        panel.commands.perform(command)
                    }
                }
            }
            .controlSize(.small)
        }
    }
}

/// Facts beside each other, as many in a line as fit.
struct FactsLine: View {
    let facts: [String]

    var body: some View {
        ForEach(facts, id: \.self) { fact in
            Text(fact).monospacedDigit().fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A part of the page that could not be read, while the rest of it works.
struct PanelProblem: View {
    let words: ErrorWords
    let tryAgain: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Label(words.sentence, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Try Again", action: tryAgain).controlSize(.small)
        }
    }
}
