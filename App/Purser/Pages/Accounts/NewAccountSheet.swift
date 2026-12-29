import PurserKit
import SwiftUI

/// File a new account, or an asset that is valued by hand.
struct NewAccountSheet: View {
    let today: LedgerDay
    let save: (NewAccount) async throws -> Void

    @State private var new = NewAccount()
    @State private var showsPath = false
    @Environment(\.values) private var values

    var body: some View {
        FormSheet(
            title: "New Account", action: new.form == .account ? "Add Account" : "Add Asset",
            isReady: { new.problem(values) == nil && !$0.hasTypedProblem },
            save: { try await save(new) }
        ) {
            Picker("Add", selection: $new.form) {
                Text("Account").tag(NewAccount.Form.account)
                Text("Asset").tag(NewAccount.Form.asset)
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("Add")
            .fixedSize()
            TextField(
                "Name", text: $new.name,
                prompt: Text(new.form == .account ? "Everyday Checking" : "Main house")
            )
            // Beside a title that shows, VoiceOver needs it said here too.
            .accessibilityLabel("Name")
            switch new.form {
            case .account: account
            case .asset: asset
            }
            path
            if new.form == .asset {
                Text(
                    "The purchase price is recorded as money put in on the purchase date. Record "
                        + "its value later from the asset's page (an appraisal or an estimate); "
                        + "the difference counts as a change in value."
                )
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: 440)
    }

    @ViewBuilder private var account: some View {
        Picker("Account type", selection: $new.type) {
            ForEach(NewAccount.types, id: \.self) { type in
                Label(words(.accountType, type), systemImage: AccountSymbols.name(type: type))
                    .tag(type)
            }
        }
        .accessibilityLabel("Account type")
        TextField("Currency", text: $new.currency, prompt: Text("USD"))
            .accessibilityLabel("Currency")
        problem("currency")
    }

    @ViewBuilder private var asset: some View {
        Picker("Kind", selection: $new.assetKind) {
            ForEach(ChoiceKind.assetKind.words, id: \.code) { kind in
                Label(kind.words, systemImage: AccountSymbols.asset(kind.code)).tag(kind.code)
            }
        }
        .accessibilityLabel("Kind")
        LabeledContent("Purchased on") {
            HStack {
                Toggle(
                    "Has a purchase date",
                    isOn: Binding {
                        new.purchasedOn != nil
                    } set: {
                        new.purchasedOn = $0 ? today : nil
                    }
                )
                .labelsHidden()
                DateFieldView(
                    value: Binding {
                        new.purchasedOn ?? today
                    } set: {
                        new.purchasedOn = $0
                    }, today: today, latest: today
                )
                .environment(
                    \.formField, FormFieldName(id: "purchased", label: "Purchased on")
                )
                .disabled(new.purchasedOn == nil)
            }
        }
        FormRow("Purchase price", field: "price") {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                AmountFieldView(value: $new.price, currency: "USD")
                ReadingText(new.price.map { values.asRead($0, currency: "USD") })
            }
            problem("price")
        }
        TextField(
            "Description", text: $new.description, prompt: Text("An address, a VIN, a note"),
            axis: .vertical
        )
        .lineLimit(2...4)
        .accessibilityLabel("Description")
        // Rows of their own: the form puts them under the field, not under its label.
        Text("Stored encrypted").font(.subheadline).foregroundStyle(.secondary)
        problem("description")
    }

    /// Few people care where an account sits in the ledger, so it is asked for only on request.
    @ViewBuilder private var path: some View {
        DisclosureGroup("Ledger path", isExpanded: $showsPath) {
            TextField("Ledger path", text: $new.path, prompt: Text(new.usualPath))
                .labelsHidden()
        }
    }

    @ViewBuilder private func problem(_ field: String) -> some View {
        if let problem = new.problem(values), problem.field == field {
            ProblemText(problem.message)
        }
    }

    private func words(_ kind: ChoiceKind, _ code: String) -> String {
        kind.words.first { $0.code == code }?.words ?? code
    }
}

extension NewAccountSheet {
    /// Asks for a new account on `window`, and opens it there once it is made.
    static func present(
        session: AppSession, in window: NSWindow, open: @escaping (Route) -> Void
    ) {
        guard let today = session.today else { return }
        NewAccountSheet(today: today) { [weak session, weak window] new in
            guard let client = session?.client else { throw CancellationError() }
            let made = try await new.create(client, today: today)
            session?.reads?.refresh("/accounts", "/charts/net-worth")
            open(.account(made.id, transaction: nil))
            if let alert = made.alert, let window { say(alert, after: window) }
        }
        .environment(\.values, session.values)
        .present(in: window)
    }

    /// Once the sheet is gone: an alert on it would go with it.
    private static func say(_ alert: String, after window: NSWindow) {
        Task { [weak window] in
            await window?.withoutSheets()
            guard let window else { return }
            let box = NSAlert()
            box.alertStyle = .warning
            box.messageText = "The Purchase Price Was Not Recorded"
            box.informativeText = alert
            box.addButton(withTitle: "OK")
            _ = await box.beginSheetModal(for: window.frontSheet)
        }
    }
}
