import AppKit
import PurserKit
import SwiftUI

/// Settings › General: the person's own account, and for an administrator how the household's
/// ledger behaves.
@MainActor @Observable final class GeneralPane: RowLanding {
    @ObservationIgnored let session: AppSession
    @ObservationIgnored let account: YourAccount
    @ObservationIgnored let settings: ServerSettingsModel
    @ObservationIgnored let place = PanePlace()
    /// How often a link led to the account, which is at the top.
    private(set) var landings = 0

    init(session: AppSession) {
        self.session = session
        account = YourAccount(session: session)
        settings = ServerSettingsModel(session: session)
    }

    static func make(_ session: AppSession) -> NSViewController {
        let pane = GeneralPane(session: session)
        return SettingsPaneController(
            place: pane.place, landing: pane, follow: pane.follow,
            content: GeneralPaneView(pane: pane))
    }

    var isAdministrator: Bool { session.person?.isAdministrator == true }

    func land(on row: String) { if row == "account" { landings += 1 } }

    func follow(_ shows: Bool) {
        shows ? account.start() : account.stop()
        // The server gives its settings to administrators only.
        shows && isAdministrator ? settings.start() : settings.stop()
    }

    func changePassword() {
        guard let window = place.window else { return }
        var needsCode = false
        ChangePasswordSheet(account: account, useCode: { needsCode = true }) { [session] in
            // The change ended this Mac's sign-in too. The main windows close, the Connect window
            // opens, and the browser asks for the new password.
            await session.connect.signOut()
            session.connect.signIn()
        }
        .presentPrivately("Change Password", in: window) { [weak self, weak window] in
            guard needsCode else { return }
            Task {
                await window?.withoutSheets()
                self?.useCode()
            }
        }
    }

    /// The sheet of the Connect window, for somebody who is signed in.
    func useCode() {
        guard let window = place.window else { return }
        let setup = session.setup
        ResetSheet(help: { setup.passwordHelp }, email: account.email) { [session] in
            // The server ended this Mac's sign-in with it. The Connect window says what to do.
            guard try await setup.setPassword($0) else { return }
            Task { await session.connect.signOut() }
        }
        .presentPrivately(ResetSheet.title, in: window)
        Task { await setup.readPasswordHelp() }
    }
}

struct GeneralPaneView: View {
    let pane: GeneralPane

    var body: some View {
        PaneScroll(landings: pane.landings) {
            Form {
                account
                if pane.isAdministrator {
                    Divider().padding(.vertical, 8)
                    if let settings = pane.settings.settings {
                        household(settings)
                    } else if let problem = pane.settings.problem {
                        FailureView(words: problem)
                    }
                    Divider().padding(.vertical, 8)
                    reach
                }
            }
            .formStyle(.columns)
        }
    }

    // MARK: Your account

    @ViewBuilder private var account: some View {
        SettingRow(label: "Your account:") {
            if !pane.account.email.isEmpty {
                Text(verbatim: pane.account.email).textSelection(.enabled)
            }
            switch pane.account.hasPassword {
            case true:
                Button("Change Password…", action: pane.changePassword)
                    .accessibilityIdentifier("general.change-password")
            case false: SettingHelp(PasswordWords.ssoOnly)
            default: EmptyView()
            }
            if let problem = pane.account.problem { FailureView(words: problem) }
        }
    }

    // MARK: The household's settings

    private func send(_ change: SettingChange) async throws {
        try await pane.settings.apply(change)
    }

    @ViewBuilder private func household(_ settings: ServerSettings) -> some View {
        SettingRow(label: "Household time zone:", help: GeneralWords.timeZoneHelp) {
            TimeZoneSetting(zone: settings.timeZone) { try await send(.timeZone($0)) }
        }
        SettingRow(label: "Matching:") {
            SettingPicker(
                label: "Matching", id: "general.matching", value: settings.autoMatch,
                choices: ["when_certain", "recommend"].map {
                    ($0, pane.session.values.choice(.autoMatch, $0))
                }
            ) { try await send(.autoMatch($0)) }
            SettingHelp(GeneralWords.matchingTitle + ".")
            DisclosureGroup("When a match is certain") {
                SettingHelp(GeneralWords.matchingHelp).padding(.top, 4)
            }
            .font(.subheadline)
            .frame(maxWidth: 500)
            .accessibilityIdentifier("general.matching.more")
        }
        SettingRow(label: "Transfer window:", help: GeneralWords.transferHelp) {
            SettingPicker(
                label: "Transfer window", id: "general.transfer-window",
                value: settings.transferWindowDays,
                choices: GeneralWords.transferWindows.map {
                    ($0, GeneralWords.transferWindow($0))
                }
            ) { try await send(.transferWindow(days: $0)) }
        }
        days(
            .entryMatch, settings, label: "Manual transactions:",
            before: "Match to a bank transaction within",
            spoken: GeneralWords.entryLabel, id: "general.entry-days", help: GeneralWords.entryHelp)
        days(
            .attention, settings, label: "Needs attention:", before: GeneralWords.attentionLabel,
            spoken: GeneralWords.attentionLabel, id: "general.attention-days",
            help: GeneralWords.attentionHelp)
        // An older server does not have it.
        if settings.scheduleDays != nil {
            days(
                .schedules, settings, label: "Scheduled transactions:",
                before: "Create them for the next", spoken: GeneralWords.schedulesLabel,
                id: "general.schedule-days", help: GeneralWords.schedulesHelp)
        }
        SettingRow(label: "Grafana URL:", help: GeneralWords.linksHelp) {
            SettingField(
                label: "Grafana URL", id: "general.grafana", value: settings.grafanaURL ?? "",
                prompt: "https://grafana.example.com", width: 320
            ) { try await send(.grafanaURL($0.isEmpty ? nil : $0)) }
        }
    }

    private func days(
        _ setting: DaysSetting, _ settings: ServerSettings, label: String, before: String,
        spoken: String, id: String, help: String
    ) -> some View {
        SettingRow(label: label, help: help) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(before).accessibilityHidden(true)
                SettingField(
                    label: "\(spoken), days", id: id,
                    value: setting.value(in: settings).map(String.init) ?? "", width: 52,
                    unit: "days"
                ) { text in
                    try await send(setting.change(typed: text))
                }
            }
        }
    }

    // MARK: How Purser is reached

    @ViewBuilder private var reach: some View {
        if let network = pane.settings.network {
            let untold = network.untold(at: pane.session.trustedOrigin)
            SettingRow(label: "Where agents connect:") {
                HStack {
                    Text(verbatim: network.agentURL).textSelection(.enabled)
                    CopyButton(title: "Copy", id: "general.agent-url.copy") { network.agentURL }
                }
                if untold.isEmpty {
                    ForEach(network.agentWarnings, id: \.self) { ProblemText($0) }
                } else {
                    ForEach(untold, id: \.self) { AdviceView(advice: $0) }
                }
            }
            SettingRow(label: "How Purser is reached:") {
                Text(verbatim: network.mode).fixedSize(horizontal: false, vertical: true)
                ForEach(network.notes, id: \.self) { SettingHelp($0) }
                ForEach(network.warnings.filter { !network.agentWarnings.contains($0) }, id: \.self)
                { ProblemText($0) }
                SettingHelp("It is set where Purser is installed, not here.")
                HStack(spacing: 16) {
                    if let guide = network.guide {
                        Link("Reach Purser from other machines", destination: guide)
                    }
                    if let guide = network.proxyGuide {
                        Link("Put Purser behind a reverse proxy", destination: guide)
                    }
                }
                .font(.subheadline)
            }
        } else if let problem = pane.settings.networkProblem {
            FailureView(words: problem)
        }
    }
}
