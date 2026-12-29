import PurserKit
import SwiftUI

/// The Connections pane's layout: the outline, what there is to know of the selected line, and the
/// settings all connections share.
struct ConnectionsView: View {
    let pane: ConnectionsPane
    @Environment(\.values) private var values

    private var model: ConnectionsModel { pane.model }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            overview
            VStack(alignment: .leading, spacing: 6) {
                PaneTableView(table: pane.list, rows: nil, problem: nil, height: nil)
                buttons
            }
            ScrollView {
                FeedDetails(pane: pane).frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 92)
            if model.isAdministrator {
                Divider()
                FeedSettings(pane: pane)
            }
        }
        .padding(20)
    }

    private var overview: some View {
        let words = FeedConnection.overview(
            model.connections, schedule: model.config?.schedule, values: values, now: .now)
        return HStack(alignment: .firstTextBaseline) {
            if let failure = model.failure, !model.hasRead {
                FailureView(words: failure)
            } else if model.hasRead {
                Text(words.detail ?? "")
                Spacer()
                StateLabel(state: words.state)
            } else {
                Text("Loading…").foregroundStyle(.secondary)
            }
        }
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            if model.isAdministrator {
                ListButtons(
                    add: ("Add a SimpleFIN Connection", !pane.work.isBusy, pane.add),
                    remove: (
                        "Remove Connection", pane.canRemove(pane.selection),
                        { pane.remove(pane.selection) }
                    ))
            }
            Button("Sync Now") { pane.sync(pane.selection) }
                .disabled(!pane.canSync(pane.selection))
                .help(pane.syncLimit ?? "")
            if model.isAdministrator {
                Button("Map…") { pane.map(pane.selection) }.disabled(!pane.canMap(pane.selection))
                Button(pane.ignoreTitle(pane.selection)) { pane.toggleIgnored(pane.selection) }
                    .disabled(!pane.canIgnore(pane.selection))
            }
            Menu {
                let actions = pane.moreActions(pane.selection)
                ForEach(actions.indices, id: \.self) { place in
                    Button(actions[place].title, action: actions[place].act)
                        .disabled(!actions[place].isOn)
                }
            } label: {
                Image(systemName: "ellipsis.circle").accessibilityLabel("More")
            }
            .fixedSize()
            .help("Older history, a date range, and how balances are compared")
            Spacer()
            if pane.work.isBusy || pane.isSyncing {
                ProgressView().controlSize(.small)
                    .accessibilityLabel(pane.isSyncing ? "Syncing" : "Working")
            }
        }
    }
}

/// What the last action did, and what the selected line's own row does not say.
private struct FeedDetails: View {
    let pane: ConnectionsPane
    @Environment(\.values) private var values

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let words = pane.work.note ?? pane.syncWords {
                Text(words).textSelection(.enabled)
            } else if let limit = pane.syncLimit {
                Text(limit)
            }
            ForEach(pane.repairs, id: \.self) { repair in
                let words = repair.words(values, name: pane.model.name(at:))
                if repair.postponed == nil {
                    Text(words).textSelection(.enabled)
                } else {
                    StateLabel(state: FeedState(words, .warning))
                }
            }
            switch pane.selection?.kind {
            case .connection: connection
            case .bank(let bank):
                if bank.issue != nil || bank.needsLogin { StateLabel(state: bank.state) }
                Text(bank.words(values))
                // What to do about it stands first; the bank's own words follow.
                if bank.needsLogin, let message = bank.issue?.message { SettingHelp(message) }
                if let leftOut = bank.leftOut(values) { SettingHelp(leftOut) }
                if bank.needsRepair, pane.model.plaid != nil {
                    Button("Repair…", action: pane.showPlaid)
                }
            case .account(let account):
                if let connection = pane.selection?.connection {
                    ForEach(pane.model.notes(on: account, in: connection), id: \.self) {
                        Text($0)
                    }
                    comparison(account)
                }
            case nil: EmptyView()
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var connection: some View {
        if let connection = pane.selection?.connection {
            if connection.isRemoved {
                Text(
                    "This connection no longer syncs. Its accounts keep their history and are "
                        + "manual until you map them to another connection.")
            } else {
                ForEach(connection.problems(values), id: \.self) { StateLabel(state: $0) }
                Text(
                    (connection.canFetchRange
                        ? "Fetches today: \(connection.fetchesToday) of 24 · " : "")
                        + FeedWords.history(connection, values))
                if !connection.messages.isEmpty {
                    Text(
                        verbatim: "\(connection.providerName) reported with the latest sync:")
                    ForEach(connection.messages, id: \.self) { SettingHelp($0) }
                }
            }
        }
    }

    /// The web's "Compared with Purser".
    @ViewBuilder private func comparison(_ account: FeedAccount) -> some View {
        if account.mappedID != nil, let ledger = account.ledgerBalance {
            let difference = account.difference.map {
                "\(values.money($0, currency: account.currency)) off"
            }
            let words =
                "Compared with Purser: \(difference ?? "matches") "
                + "(\(values.money(ledger, currency: account.currency)) in Purser"
                + (account.basis.map { ", \($0.name)" } ?? "") + ")"
            StateLabel(state: FeedState(words, difference == nil ? .good : .warning))
                .help(FeedWords.comparedHelp)
        }
    }
}

/// When the banks are asked, when a balance counts as stale, and Plaid.
private struct FeedSettings: View {
    let pane: ConnectionsPane
    @Environment(\.values) private var values
    /// The time in the field, which is saved a moment after the last change.
    @State private var time = Date.distantPast

    var body: some View {
        Form {
            if let config = pane.model.config {
                if let schedule = config.schedule { times(schedule, config) }
                LabeledContent("Stale after") {
                    VStack(alignment: .leading, spacing: 3) {
                        AppliedField(
                            label: "Stale after", value: config.staleDays.map(String.init) ?? "",
                            width: 48, unit: "days", save: pane.save(staleDays:))
                        SettingHelp(SyncTimes.staleHelp)
                    }
                }
                LabeledContent("Plaid") {
                    if let plaid = pane.model.plaid {
                        HStack(alignment: .firstTextBaseline) {
                            Button("Keys and Links…", action: pane.showPlaid)
                            Text(plaid.isConfigured ? "Keys are set" : "Keys are not set")
                                .foregroundStyle(.secondary)
                        }
                    } else if !config.hasPlaid {
                        SettingHelp("Coming soon. \(FeedProvider.plaid.soon)")
                    }
                }
            }
        }
        .formStyle(.columns)
        .environment(\.settingHelpWidth, 560)
    }

    @ViewBuilder private func times(_ schedule: SyncTimes, _ config: ServerConfig) -> some View {
        let zone = values.timeZone.identifier
        LabeledContent("Sync schedule") {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Picker(
                        "Sync schedule",
                        selection: Binding {
                            schedule.preset
                        } set: {
                            pane.save(
                                SyncTimes(
                                    preset: $0, hour: schedule.hour, minute: schedule.minute))
                        }
                    ) {
                        ForEach(SyncTimes.Preset.allCases) {
                            Text(values.choice(.syncSchedule, $0.rawValue)).tag($0)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    if schedule.preset == .daily {
                        DatePicker(
                            String("Time (\(zone))"), selection: $time,
                            displayedComponents: .hourAndMinute
                        )
                        .labelsHidden()
                        .datePickerStyle(.field)
                        .environment(\.timeZone, .gmt)
                        .onChange(of: time) {
                            pane.saveSoon(schedule.at(time, in: .gmt))
                        }
                        Text(zone).foregroundStyle(.secondary)
                    }
                }
                SettingHelp(help(schedule, config))
            }
        }
        .onChange(of: schedule, initial: true) {
            time = SyncTimes.moment(schedule.hour, schedule.minute, in: .gmt)
        }
    }

    private func help(_ schedule: SyncTimes, _ config: ServerConfig) -> String {
        var words = [SyncTimes.help]
        if !config.reschedulesAtOnce { words.append(SyncTimes.laterHelp) }
        // Only a zone that changes its clocks has something to explain.
        if schedule.preset == .daily,
            values.timeZone.nextDaylightSavingTimeTransition(after: .now) != nil
        {
            words.append(SyncTimes.clockChanges)
        }
        return words.joined(separator: " ")
    }
}
