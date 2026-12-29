import PurserKit
import SwiftUI

/// Says which Purser account a bank account feeds. It starts from the server's proposal.
struct MapSheet: View {
    @State var mapping: AccountMapping
    let today: LedgerDay
    let save: (AccountMapping) async throws -> Void

    @State private var showsPath = false
    @Environment(\.values) private var values

    var body: some View {
        FormSheet(
            title: "Map \(mapping.bankName)", action: "Map Account",
            isReady: { mapping.isReady && !$0.hasTypedProblem },
            save: { try await save(mapping) }
        ) {
            if !mapping.existing.isEmpty {
                Picker("Map to", selection: $mapping.isNew) {
                    Text("A new Purser account").tag(true)
                    Text("An existing account").tag(false)
                }
                .pickerStyle(.radioGroup)
                .accessibilityLabel("Map to")
            }
            if mapping.isNew { new } else { existing }
            if let note = mapping.duplicateNote { SettingHelp(note) }
            if mapping.canStartFromBalance {
                Toggle("Start from the bank's balance", isOn: $mapping.startsFromBalance)
                SettingHelp(AccountMapping.balanceHelp)
            }
            SettingHelp(AccountMapping.importHelp)
        }
        .environment(\.settingHelpWidth, 320)
        .frame(width: 480)
    }

    @ViewBuilder private var new: some View {
        TextField("Account name", text: $mapping.name).accessibilityLabel("Account name")
        Picker("Account type", selection: $mapping.type) {
            ForEach(AccountMapping.types, id: \.self) { type in
                Label(
                    values.choice(.accountType, type), systemImage: AccountSymbols.name(type: type)
                )
                .tag(type)
            }
        }
        .accessibilityLabel("Account type")
        SettingHelp(
            [mapping.typeNote, AccountMapping.typeHelp].compactMap(\.self).joined(separator: " "))
        DisclosureGroup("Ledger path", isExpanded: $showsPath) {
            TextField(
                "Ledger path",
                text: Binding {
                    mapping.path
                } set: {
                    mapping.type(path: $0)
                }
            )
            .labelsHidden()
        }
    }

    @ViewBuilder private var existing: some View {
        Picker("Purser account", selection: $mapping.account) {
            Text("Choose an account…").tag(String?.none)
            ForEach(mapping.existing) { Text($0.words(values)).tag(Optional($0.id)) }
        }
        .accessibilityLabel("Purser account")
        if let start = mapping.importsFrom {
            FormRow("Import transactions from", field: "start") {
                DateFieldView(
                    value: Binding {
                        start
                    } set: {
                        mapping.importsFrom = $0
                    }, today: today)
            }
        }
        if let help = mapping.startHelp(values) { SettingHelp(help) }
    }
}

/// Takes a setup token from SimpleFIN Bridge.
struct AddConnectionSheet: View {
    let save: (String) async throws -> Void
    @State private var token = ""

    var body: some View {
        FormSheet(
            title: "Add a SimpleFIN Connection", action: "Connect",
            field: { _ in "token" },
            isReady: { _ in !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty },
            save: { try await save(token) }
        ) {
            FormRow("Setup token", field: "token") {
                TextField("Setup token", text: $token, prompt: Text("aHR0cHM6Ly9…"))
                    .labelsHidden()
            }
            SettingHelp(FeedWords.addHelp)
        }
        .environment(\.settingHelpWidth, 320)
        .frame(width: 460)
    }
}

/// Fetches a stretch of days again. It stays open to say what came, and for another stretch.
struct RangeSheet: View {
    let today: LedgerDay
    let accounts: [ConnectionsModel.FetchTarget]
    /// The accounts are the paths of the chosen ones.
    let fetch: (LedgerDay, LedgerDay, Set<String>) async throws -> String

    @State private var start: LedgerDay
    @State private var end: LedgerDay
    @State private var chosen: Set<String> = []
    @State private var state = FormState()
    @State private var result: String?
    @Environment(\.sheet) private var sheet

    init(
        today: LedgerDay, accounts: [ConnectionsModel.FetchTarget],
        fetch: @escaping (LedgerDay, LedgerDay, Set<String>) async throws -> String
    ) {
        self.today = today
        self.accounts = accounts
        self.fetch = fetch
        _start = State(initialValue: today.adding(days: -29))
        _end = State(initialValue: today)
    }

    private var problem: String? {
        if start > end { return "The first day must not be after the last." }
        return end.ordinal - start.ordinal >= 90 ? "At most 90 days per run." : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Re-fetch a Date Range").font(.headline).accessibilityAddTraits(.isHeader)
                .sheetName("Re-fetch a Date Range")
            Form {
                FormRow("From", field: "start") {
                    DateFieldView(value: $start, today: today, latest: today)
                }
                FormRow("To", field: "end") {
                    DateFieldView(value: $end, today: today, latest: today)
                    if let problem { ProblemText(problem) }
                }
                if !accounts.isEmpty {
                    FormRow("Accounts", field: "accounts") {
                        AccountChecks(accounts: accounts, chosen: $chosen)
                    }
                }
                SettingHelp(FeedWords.rangeHelp)
            }
            .formStyle(.columns)
            .disabled(state.isSaving)
            if let result { Text(result).textSelection(.enabled) }
            if let failure = state.failure { FailureView(words: failure) }
            HStack {
                if state.isSaving {
                    ProgressView().controlSize(.small).accessibilityLabel("Fetching")
                }
                Spacer()
                Button("Done") { sheet?.close() }.keyboardShortcut(.cancelAction)
                Button("Fetch", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(problem != nil || state.hasTypedProblem)
            }
            .disabled(state.isSaving)
        }
        .environment(\.settingHelpWidth, 370)
        .padding(20)
        .frame(width: 460)
        .environment(\.formState, state)
    }

    private func submit() {
        guard state.begin() else { return }
        result = nil
        Task {
            do {
                let said = try await fetch(start, end, chosen)
                state.finish()
                result = said
                AccessibilityNotification.Announcement(said).post()
            } catch {
                AccessibilityNotification.Announcement(state.fail(error, field: nil)).post()
            }
        }
    }
}

/// The accounts to fetch for, each with a checkbox. More than a few scroll.
private struct AccountChecks: View {
    let accounts: [ConnectionsModel.FetchTarget]
    @Binding var chosen: Set<String>

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if accounts.count > 6 {
                ScrollView { checks.padding(6) }
                    .frame(height: 132)
                    .border(Color(nsColor: .separatorColor))
            } else {
                checks
            }
            SettingHelp("None selected means all.")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Accounts")
    }

    private var checks: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(accounts) { account in
                Toggle(account.name, isOn: isChosen(account.id))
                    .toggleStyle(.checkbox)
                    .accessibilityIdentifier("range.account.\(account.name)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func isChosen(_ id: String) -> Binding<Bool> {
        Binding {
            chosen.contains(id)
        } set: {
            if $0 { chosen.insert(id) } else { chosen.remove(id) }
        }
    }
}

/// The balances the banks report beside Purser's, and what each is compared on.
struct BasisSheet: View {
    let model: ConnectionsModel
    let connection: String
    let work: PaneWork
    @State private var failure: ErrorWords?
    @Environment(\.sheet) private var sheet
    @Environment(\.values) private var values

    private var accounts: [FeedAccount] {
        model.connections.first { $0.id == connection }.map(model.compared) ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("How Balances Are Compared").font(.headline).accessibilityAddTraits(.isHeader)
                .sheetName("How Balances Are Compared")
            SettingHelp(FeedWords.comparisonHelp)
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                GridRow {
                    Text("Purser Account")
                    Text("Bank Balance").gridColumnAlignment(.trailing)
                    Text("Purser Balance").gridColumnAlignment(.trailing)
                    Text("Difference").gridColumnAlignment(.trailing)
                    Text("Basis")
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                Divider()
                ForEach(accounts, id: \.mappedID) { row($0) }
            }
            if let failure { FailureView(words: failure) }
            HStack {
                Spacer()
                Button("Done") { sheet?.close() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 720)
    }

    private func row(_ account: FeedAccount) -> some View {
        let name = model.name(of: account) ?? account.name
        return GridRow {
            Text(name).lineLimit(1)
            amount(account.balance, account)
            amount(account.ledgerBalance, account)
            if account.difference == nil {
                Text("none").foregroundStyle(.secondary)
            } else {
                amount(account.difference, account)
                    .foregroundStyle(Color(nsColor: .readableOrange))
            }
            Picker(
                String("Basis for \(name)"),
                selection: Binding {
                    account.isPinned ? account.basis : nil
                } set: {
                    pin($0, account)
                }
            ) {
                ForEach(BasisChoice.all(account)) { Text($0.title).tag($0.basis) }
            }
            .labelsHidden()
            .fixedSize()
            .help(account.basis?.help ?? "")
        }
    }

    private func amount(_ money: Money?, _ account: FeedAccount) -> some View {
        Text(values.money(money, currency: account.currency)).monospacedDigit()
    }

    private func pin(_ basis: BalanceBasis?, _ account: FeedAccount) {
        failure = nil
        Task {
            do { try await work.commit { try await model.setBasis(basis, of: account) } } catch {
                failure = ErrorWords(error)
            }
        }
    }
}
