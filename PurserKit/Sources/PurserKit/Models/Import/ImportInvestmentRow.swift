import Foundation

/// An investment account's row, in the step of its own that a Quicken file has.
public struct ImportInvestmentRow: Identifiable, Hashable, Sendable {
    public struct Note: Hashable, Sendable {
        public let text: String
        /// It does not come across as it is in the file.
        public let isWarning: Bool
    }

    public let account: ImportInvestments.Account
    public let kind: String
    public let chosen: ImportTargetChoice
    public let choices: [ImportAccountRow.Choice]
    public let outcome: String
    public let comesAcross: String
    public let notes: [Note]

    public var id: String { account.fileAccount }

    init(
        _ account: ImportInvestments.Account, in half: ImportInvestments,
        plan: ImportInvestments.Plan?, request: ImportRequest, known: [ImportPurserAccount],
        values: Values
    ) {
        self.account = account
        let name = account.fileAccount
        kind =
            account.quickenType
            + (account.closed ? " · closed \(account.closedOn?.prefix(4) ?? "")" : "")
        let brokerages = known.filter { $0.type == "brokerage" && !$0.isVirtual }
        choices =
            [
                ImportAccountRow.Choice(
                    choice: .create(type: "brokerage"), title: "Create New: \(name)")
            ]
            + brokerages.filter { !$0.isClosed || request.target(of: name) == .account($0.path) }
            .map {
                ImportAccountRow.Choice(
                    choice: .account(path: $0.path),
                    title: $0.name + ($0.isClosed ? " (closed)" : ""))
            }
        switch request.target(of: name) {
        case nil, .leaveOut:
            chosen = .leaveOut
            outcome = "Transfers into it import as one-sided rows"
            comesAcross = "Nothing: left out"
            notes = []
            return
        case .create:
            chosen = .create(type: "brokerage")
            outcome = "Holdings you enter yourself"
        case .account(let path):
            let found = brokerages.first { $0.path == path || $0.id == path }
            chosen = .account(path: found?.path ?? path)
            let how = account.suggestedPath == found?.path ? "Same name" : "Chosen"
            outcome = found.map { how + ($0.hasFeed ? " · Bank feed" : "") } ?? ""
        }
        var across =
            values.count(account.securities, "security", "securities") + ", "
            + values.count(account.shareChanges, "share-count change")
        if account.cashLines > 0 { across += "; \(values.count(account.cashLines, "cash row"))" }
        comesAcross = across
        notes = Self.notes(
            plan, splits: half.downloadedSplits.filter { $0.fileAccount == name }, values)
    }

    private static func notes(
        _ plan: ImportInvestments.Plan?, splits: [ImportInvestments.Split], _ values: Values
    ) -> [Note] {
        var notes: [Note] = []
        if let cutoff = plan?.cutoff {
            notes.append(
                Note(
                    text: "Holdings before \(values.day(cutoff)) come from the file, from then on "
                        + "from the feed.", isWarning: false))
        }
        for split in splits {
            notes.append(
                Note(
                    text: "Quicken downloaded a \(split.ratio) split of "
                        + "\(split.symbol ?? split.security) on \(values.day(split.on)) that the "
                        + "file never entered. The share counts import as typed; record the split "
                        + "afterwards if it happened.", isWarning: false))
        }
        notes += (plan?.conflicts ?? []).map { Note(text: $0.detail, isWarning: true) }
        notes += (plan?.cutoffNotes ?? []).map {
            Note(text: "At the cutoff, \($0.detail)", isWarning: true)
        }
        return notes
    }
}

extension ImportPreview {
    /// The securities the server wants a symbol for, of the accounts `request` imports.
    func securitiesWithoutTicker(_ request: ImportRequest) -> [String] {
        let wanted = Set(
            (investments?.accounts ?? []).filter { account in
                request.target(of: account.fileAccount).map { $0 != .leaveOut } ?? false
            }.flatMap { $0.plan?.needsSymbol ?? [] })
        return (investments?.securities ?? []).map(\.security).filter(wanted.contains)
    }

    /// Those of them that have none yet.
    func symbolsNeeded(_ request: ImportRequest) -> [String] {
        securitiesWithoutTicker(request).filter {
            request.symbol(of: $0).trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    /// The request makes an account whose holdings are entered by hand, as only an admin may.
    func createsInvestments(_ request: ImportRequest) -> Bool {
        investmentAccounts.contains { request.target(of: $0.fileAccount)?.isCreate ?? false }
    }
}
