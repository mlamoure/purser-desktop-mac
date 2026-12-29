import AppKit
import PurserKit
import SwiftUI

/// Plaid: the household's own keys, the links made with them, and a new one. Signing in happens on
/// Plaid's page in the browser while the sheet waits.
struct PlaidSheet: View {
    let model: ConnectionsModel
    let work: PaneWork

    @State private var clientID = ""
    @State private var secret = ""
    @State private var environment = "sandbox"
    @State private var test: TestResult?
    @State private var hasAgreed = false
    @State private var visit: PlaidVisit?
    @State private var note: String?
    @State private var failure: ErrorWords?
    @State private var isBusy = false
    @Environment(\.sheet) private var sheet
    @Environment(\.values) private var values

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Plaid").font(.headline).accessibilityAddTraits(.isHeader)
                .sheetName("Plaid")
            SettingHelp(PlaidStatus.keysHelp)
            if let plaid = model.plaid {
                keys(plaid)
                Divider()
                if !plaid.items.isEmpty {
                    links(plaid)
                    Divider()
                }
                link(plaid)
            }
            if let note { Text(note).fixedSize(horizontal: false, vertical: true) }
            if let failure { FailureView(words: failure) }
            HStack {
                if isBusy { ProgressView().controlSize(.small).accessibilityLabel("Working") }
                Spacer()
                Button("Done") { sheet?.close() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 540)
        .onAppear { environment = model.plaid?.environment ?? environment }
        .task(id: visit?.session.id) { await follow() }
    }

    // MARK: Keys

    private func keys(_ plaid: PlaidStatus) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(plaid.keyWords(values)).fixedSize(horizontal: false, vertical: true)
            Form {
                SecureField("Client ID", text: $clientID, prompt: prompt(plaid.hasClientID))
                    .accessibilityLabel("Client ID, \(plaid.hasClientID ? "set" : "not set")")
                SecureField("Secret", text: $secret, prompt: prompt(plaid.hasSecret))
                    .accessibilityLabel("Secret, \(plaid.hasSecret ? "set" : "not set")")
                Picker("Environment", selection: $environment) {
                    ForEach(PlaidStatus.environments, id: \.self) {
                        Text(PlaidStatus.name(environment: $0, values)).tag($0)
                    }
                }
                .accessibilityLabel("Environment")
                .fixedSize()
            }
            .formStyle(.columns)
            if let test { TestWords(result: test) }
            HStack {
                Button("Save Keys") {
                    run {
                        try await work.commit {
                            try await model.savePlaid(
                                clientID: clientID, secret: secret, environment: environment)
                        }
                        clientID = ""
                        secret = ""
                    }
                }
                .disabled(isBusy || clientID.isEmpty || secret.isEmpty)
                Button("Test These Keys") { run { test = try await model.testPlaid() } }
                    .disabled(isBusy || !plaid.isConfigured)
                Button("Remove Keys…", action: removeKeys)
                    .disabled(isBusy || !plaid.canRemoveKeys)
                Spacer()
                Link("Plaid Dashboard", destination: PlaidStatus.dashboard)
            }
        }
    }

    private func removeKeys() {
        work.ask(
            "Remove the Plaid keys?",
            detail: "Purser cannot show them again. Linking through Plaid needs both entered anew.",
            action: "Remove Keys"
        ) {
            run { try await work.commit { try await model.removePlaidKeys() } }
        }
    }

    private func prompt(_ isSet: Bool) -> Text { Text(isSet ? "set" : "not set") }

    // MARK: Links

    private func links(_ plaid: PlaidStatus) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(plaid.items) { item in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                        SettingHelp(item.words(values))
                        if let problem = item.problem { ProblemText(problem) }
                    }
                    Spacer()
                    if item.problem != nil {
                        Button("Repair") { start(repairing: item.id) }
                            .accessibilityLabel(Text(verbatim: "Repair \(item.name)"))
                    }
                    Button("Remove from Plaid…") { remove(item) }
                        .accessibilityLabel(Text(verbatim: "Remove \(item.name) from Plaid…"))
                }
                .disabled(isBusy)
            }
        }
    }

    private func remove(_ item: PlaidStatus.Item) {
        work.ask(
            "Remove \(item.name) from Plaid?", detail: PlaidStatus.removalWarning,
            action: "Remove from Plaid"
        ) {
            run {
                try await work.commit {
                    let said = try await model.remove(item)
                    note = said
                }
            }
        }
    }

    // MARK: A new link

    @ViewBuilder private func link(_ plaid: PlaidStatus) -> some View {
        if let visit {
            Text(visit.session.words(values)).fixedSize(horizontal: false, vertical: true)
            HStack {
                if visit.session.isWaiting {
                    ProgressView().controlSize(.small).accessibilityLabel("Waiting for Plaid")
                    if let page = visit.page {
                        Button("Open Plaid") { NSWorkspace.shared.open(page) }
                    }
                } else {
                    Button("Dismiss") { self.visit = nil }
                }
            }
        } else if plaid.isConfigured {
            VStack(alignment: .leading, spacing: 8) {
                SettingHelp(plaid.estimate(values))
                Text(PlaidStatus.linkWarning).fixedSize(horizontal: false, vertical: true)
                if !plaid.items.isEmpty { Text(PlaidStatus.repairInstead) }
                Toggle(PlaidStatus.linkConsent, isOn: $hasAgreed)
                HStack {
                    Button("Start the Link") { start() }.disabled(isBusy || !hasAgreed)
                    if let waiting = plaid.waiting {
                        Button("Show the Link You Started") { show(waiting) }.disabled(isBusy)
                    }
                }
            }
        }
    }

    private func start(repairing connection: String? = nil) {
        run {
            let new = try await model.startLink(repairing: connection)
            hasAgreed = false
            visit = new
            if let page = new.page { NSWorkspace.shared.open(page) }
        }
    }

    private func show(_ id: String) { run { visit = try await model.check(link: id) } }

    /// Asks every four seconds until the person is done on Plaid's page.
    private func follow() async {
        while let now = visit, now.session.isWaiting {
            try? await Task.sleep(for: .seconds(4))
            if Task.isCancelled { return }
            guard let next = try? await model.check(link: now.session.id) else { continue }
            // Only the first answer has the page's address.
            visit = next.page == nil ? next.opening(now.page) : next
            if !next.session.isWaiting {
                AccessibilityNotification.Announcement(next.session.words(values)).post()
            }
        }
    }

    private func run(_ act: @escaping () async throws -> Void) {
        guard !isBusy else { return }
        isBusy = true
        failure = nil
        note = nil
        Task {
            do { try await act() } catch { failure = ErrorWords(error) }
            isBusy = false
        }
    }
}
