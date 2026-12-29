import AppKit
import PurserKit
import SwiftUI

/// One option of an account that is a setting: its name, a limit, a day, what feeds it.
struct AccountSettingSheet: View {
    let option: AccountOption
    @State var draft: AccountDraft
    let today: LedgerDay
    let isAdministrator: Bool
    let suggestion: (day: Int?, reason: String)?
    let assets: [AccountSettings]
    let writer: AccountWriter
    let window: NSWindow

    @State private var showsMore = false
    @Environment(\.values) private var values

    private var account: AccountSettings { draft.account }

    var body: some View {
        FormSheet(
            title: title, action: "Save", field: field,
            isReady: { !$0.hasTypedProblem && draft.problem(values) == nil }, save: save
        ) {
            content
        }
        // The words beside the feed's fields are the longest.
        .frame(width: option == .feed ? 580 : 460)
        .accessibilityIdentifier("account.option")
    }

    private var title: String {
        switch option {
        case .rename: "Rename \(account.name)"
        case .type: "Account Type of \(account.name)"
        case .minimumBalance: "Minimum Balance of \(account.name)"
        case .creditLimit: "Credit Limit of \(account.name)"
        case .statementDay: "Statement Closing Day of \(account.name)"
        case .kind: "Kind and Tax Type of \(account.name)"
        case .holdings: "Holdings of \(account.name)"
        case .securedBy: "What Secures \(account.name)"
        default: "Bank Feed Settings of \(account.name)"
        }
    }

    @ViewBuilder private var content: some View {
        switch option {
        case .rename: rename
        case .type:
            picker("Account type", $draft.type, .accountType, AccountSettings.everydayTypes)
            HelpText(
                "Checking, savings and cash accounts work the same way in Purser: the type changes "
                    + "the account's icon. Nothing in the register changes.")
        case .minimumBalance:
            amount("Minimum balance", $draft.minimumBalance, "min_balance")
            HelpText("Purser warns when the next 30 days project a balance below this minimum.")
        case .creditLimit:
            amount("Credit limit", $draft.creditLimit, "creditLimit")
            HelpText("Purser warns when the next 30 days project an amount owed above this limit.")
        case .statementDay: statementDay
        case .kind: kind
        case .holdings: holdings
        case .securedBy:
            Picker("Asset", selection: $draft.securedBy) {
                Text("None").tag(String?.none)
                Divider()
                ForEach(assets) { Text($0.name).tag(String?.some($0.id)) }
            }
            .accessibilityLabel("Asset")
            HelpText("The asset this loan is secured by; its page then shows its equity.")
        default: feed
        }
    }

    // MARK: Fields

    @ViewBuilder private var rename: some View {
        FormRow("Name", field: "name") {
            TextField("", text: $draft.name).accessibilityLabel("Name")
        }
        DisclosureGroup(isExpanded: $showsMore) {
            VStack(alignment: .leading, spacing: 8) {
                FormRow("Ledger path", field: "path") {
                    TextField("", text: $draft.path).accessibilityLabel("Ledger path")
                }
                HelpText("Changing the path moves this account and all accounts beneath it.")
                LabeledContent("Description") {
                    TextField("", text: $draft.description, axis: .vertical).lineLimit(2...4)
                        .accessibilityLabel("Description")
                }
            }
            .padding(.top, 6)
        } label: {
            // The words open it too, not the small triangle alone.
            Text("Ledger path and description")
                .contentShape(Rectangle())
                .onTapGesture { showsMore.toggle() }
        }
    }

    private func picker(
        _ label: String, _ value: Binding<String>, _ kind: ChoiceKind, _ codes: [String]? = nil
    ) -> some View {
        Picker(label, selection: value) {
            ForEach(codes ?? kind.words.map(\.code), id: \.self) { code in
                Text(values.choice(kind, code)).tag(code)
            }
        }
        .accessibilityLabel(label)
    }

    private func amount(_ label: String, _ value: Binding<Money?>, _ field: String) -> some View {
        FormRow(label, field: field) {
            HStack {
                AmountFieldView(value: value, currency: account.currency)
                Button("Clear") { value.wrappedValue = nil }
                    .disabled(value.wrappedValue == nil)
                    .accessibilityLabel("Clear \(label)")
            }
            problem(field)
        }
    }

    @ViewBuilder private func problem(_ field: String) -> some View {
        if let problem = draft.problem(values), problem.field == field {
            ProblemText(problem.message)
        }
    }

    @ViewBuilder private var statementDay: some View {
        FormRow("Closing day", field: "statementDay") {
            HStack {
                TextField("", text: $draft.statementDay).frame(width: 48)
                    .accessibilityLabel("Closing day")
                Button("Clear") { draft.statementDay = "" }.disabled(draft.statementDay.isEmpty)
                    .accessibilityLabel("Clear Closing Day")
            }
            problem("statementDay")
        }
        HelpText(
            "The day of the month the statement closes (a later day than the month has means its "
                + "last day). Card payments set to the statement cycle pay what the statement "
                + "showed.")
        if let suggestion {
            HelpText("Suggestion: \(suggestion.reason).")
            if let day = suggestion.day, draft.statementDay != String(day) {
                Button("Use Suggested Day \(day)") { draft.statementDay = String(day) }
            }
        }
    }

    @ViewBuilder private var kind: some View {
        optional("Kind", draft.kind, .investmentKind) { draft.choose(kind: $0) }
        optional("Group", draft.group, .investmentGroup, none: noneWords) { draft.group = $0 }
        optional("Tax type", draft.taxType, .taxTreatment, none: noneWords) { draft.taxType = $0 }
        HelpText(
            "The kind sets the group and tax type; change either for an account they do not fit "
                + "(one outside the US, say). The group is the account's heading under "
                + "Investments.")
        if account.holdingsSource == "manual" {
            picker("Lots sold first", $draft.lotMethod, .lotMethod)
            HelpText(
                "A sale that names no lots takes these first when every share is in a lot. A sale "
                    + "with shares outside every lot, and a transfer out, still name their lots.")
        }
    }

    private var noneWords: String { draft.kind == account.kind ? "Not set" : "Set by the kind" }

    /// A choice that can be unset only while it is.
    private func optional(
        _ label: String, _ value: String?, _ kind: ChoiceKind, none: String = "Not set",
        set: @escaping (String?) -> Void
    ) -> some View {
        Picker(label, selection: Binding(get: { value }, set: set)) {
            if value == nil { Text(none).tag(String?.none) }
            ForEach(kind.words, id: \.code) { Text($0.words).tag(String?.some($0.code)) }
        }
        .accessibilityLabel(label)
    }

    @ViewBuilder private var holdings: some View {
        let feed = account.feedName(values)
        if isAdministrator {
            Picker("Holdings come from", selection: $draft.holdingsSource) {
                Text("from \(feed)").tag("feed")
                Text("entered in Purser").tag("manual")
            }
            .accessibilityLabel("Holdings come from")
        }
        // Only for the source the account has: with another one these are other settings.
        if draft.holdingsSource == account.holdingsSource {
            if account.holdingsSource == "feed" {
                Toggle(
                    "Keep cash in step with the broker's balance", isOn: $draft.keepsCashInStep)
                HelpText(
                    "After each sync, Purser compares the balance the broker reported with this "
                        + "account's cash plus the holdings from the same sync. When they differ "
                        + "by a cent or more (a buy or sell the broker never sent as a "
                        + "transaction, say), it posts one “Balance adjustment (invested cash)” entry for the "
                        + "difference, which is neither spending nor income. Turning this off "
                        + "stops future adjustments; past ones stay.")
            } else if isAdministrator {
                Toggle("Feed balance is cash", isOn: $draft.feedBalanceIsCash)
                HelpText(
                    "The feed's balance for this account is its cash (a cash sweep), not the "
                        + "account's total value. When on, each sync compares that balance with "
                        + "the account's transactions and reports drift, like a checking "
                        + "account's.")
            }
        }
    }

    @ViewBuilder private var feed: some View {
        Toggle("The bank sends amounts with the opposite sign", isOn: $draft.flipsSign)
        HelpText(
            "Turn on when the bank sends this account's money in as negative and money out as "
                + "positive. Purser flips the sign of every transaction it imports from now on; "
                + "transactions already in the register keep theirs, so correct any that landed "
                + "backwards.")
        LabeledContent("First day of the bank feed") {
            HStack {
                Toggle("Has a first day", isOn: hasStart).labelsHidden()
                DateFieldView(value: start, today: today)
                    .environment(
                        \.formField, FormFieldName(id: "feedStart", label: "First day")
                    )
                    .disabled(draft.feedStart == nil)
            }
        }
        if account.isBrokerage {
            picker("Cost basis from the feed is", $draft.costBasis, .feedCostBasis)
            HelpText(
                "A cost basis that matches shares times the purchase price is the holding's total, "
                    + "and one equal to the purchase price is per share. Otherwise this says what "
                    + "the bank's cost basis is: the holding's total, its cost per share (Purser "
                    + "multiplies it by the shares), or a figure not to use (the basis stays "
                    + "unknown and no gain is shown, even when the bank sends only a purchase "
                    + "price). It applies from the next sync.")
        }
        if account.clears || account.feedBalanceIsCash {
            Picker("Drift is measured", selection: $draft.driftBasis) {
                Text("Automatically").tag(String?.none)
                Divider()
                ForEach(ChoiceKind.bankComparison.words, id: \.code) {
                    Text($0.words).tag(String?.some($0.code))
                }
            }
            .accessibilityLabel("Drift is measured")
            HelpText(
                "Measured against the ledger balance including pending transactions, or posted "
                    + "transactions only for a bank that leaves pending charges out of its "
                    + "balance.")
        }
    }

    private var hasStart: Binding<Bool> {
        Binding {
            draft.feedStart != nil
        } set: {
            draft.feedStart = $0 ? today : nil
        }
    }

    private var start: Binding<LedgerDay> {
        Binding {
            draft.feedStart ?? today
        } set: {
            draft.feedStart = $0
        }
    }

    // MARK: Saving

    /// The server refuses a path that another account has, or that is none.
    private func field(_ error: any Error) -> String? {
        option == .rename && draft.changes["path"] != nil ? "path" : nil
    }

    private func save() async throws {
        if let question = draft.question(values) {
            let isSure = await Alerts.confirm(
                question.text, detail: nil, action: question.action, undoable: false, in: window)
            guard isSure else { throw CancellationError() }
        }
        guard !draft.changes.isEmpty else { return }
        do {
            try await UndoableWrite.irreversibly(in: window) { try await writer.save(draft) }
        } catch {
            // What the server said is by a field that may be folded away.
            if field(error) != nil { showsMore = true }
            throw error
        }
    }
}
