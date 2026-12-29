import PurserKit
import SwiftUI

struct EventsView: View {
    let pane: EventsPane
    let settings: ServerSettingsModel

    private var model: EventsModel { pane.model }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(EventWords.intro)
                Text("• \(EventWords.subscriptions)")
                Text("• \(EventWords.webhooks)")
                Text(EventWords.polling)
            }
            .fixedSize(horizontal: false, vertical: true)
            Divider()
            subscriptions
            Divider()
            webhooks
        }
    }

    // MARK: Event subscriptions

    @ViewBuilder private var subscriptions: some View {
        PaneHeading("Event Subscriptions")
        SettingHelp(EventWords.subscriptionsHelp).frame(maxWidth: 640, alignment: .leading)
        if let problem = model.requestsProblem {
            FailureView(words: problem)
        } else if model.requests?.isEmpty == false {
            requests
        }
        origins
        Text("Agents' subscriptions").fontWeight(.medium)
        PaneTableView(
            table: pane.subscriptions, rows: model.subscriptions,
            problem: model.subscriptionsProblem, height: 170)
        HStack(alignment: .firstTextBaseline) {
            let subscription = pane.subscriptions.selected.row
            Button("End…", action: pane.subscriptions.deleteSelected)
                .disabled(subscription == nil)
                .accessibilityIdentifier("events.end")
            if let problem = subscription?.problem(pane.session.values, now: Date()) {
                ProblemText(problem)
            }
        }
    }

    @ViewBuilder private var requests: some View {
        let request = pane.requests.selected.row
        if model.waiting.isEmpty {
            Text("Dismissed").fontWeight(.medium)
        } else {
            Text("Waiting for you").fontWeight(.medium)
            SettingHelp(EventWords.waitingHelp)
        }
        PaneTableView(
            table: pane.requests, rows: model.waiting + model.dismissed, problem: nil, height: 190)
        if let request {
            // The table cuts a long one.
            Text(verbatim: request.origin)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 640, alignment: .leading)
                .accessibilityIdentifier("events.request.origin")
        }
        HStack {
            Button("Allow…") { request.map(pane.allow) }
                .disabled(request == nil)
                .accessibilityIdentifier("events.allow")
            Button("Dismiss") { request.map(pane.dismiss) }
                .disabled(request?.isWaiting != true)
                .accessibilityIdentifier("events.dismiss")
        }
    }

    @ViewBuilder private var origins: some View {
        if let now = settings.settings {
            VStack(alignment: .leading, spacing: 4) {
                Text("Event callback origins").fontWeight(.medium)
                SettingField(
                    label: "Event callback origins", id: "events.origins",
                    value: now.callbackOrigins.joined(separator: "\n"),
                    prompt: "https://agent-gateway.example.com", width: 440, isList: true
                ) { try await settings.apply(EventsModel.origins($0)) }
                SettingHelp(EventWords.originsHelp)
            }
        } else if let problem = settings.problem {
            FailureView(words: problem)
        }
    }

    // MARK: Webhooks

    @ViewBuilder private var webhooks: some View {
        PaneHeading("Webhooks")
        SettingHelp(EventWords.webhooksHelp).frame(maxWidth: 640, alignment: .leading)
        PaneTableView(
            table: pane.webhooks, rows: model.webhooks, problem: model.webhooksProblem, height: 190)
        let webhook = pane.webhooks.selected.row
        HStack {
            Menu {
                Button("Add Webhook…") { pane.add(.generic) }
                Button("Add for OpenClaw…") { pane.add(.openClaw) }
            } label: {
                Image(systemName: "plus")
            }
            .fixedSize()
            .help("Add Webhook…")
            .accessibilityLabel("Add a Webhook")
            .accessibilityIdentifier("webhooks.add")
            PaneSign(
                symbol: "minus", title: "Turn Off…", id: "webhooks.turn-off",
                action: pane.webhooks.deleteSelected
            )
            .disabled(webhook?.isOn != true)
            Button("Edit…") { webhook.map(pane.edit) }
                .accessibilityIdentifier("webhooks.edit")
                .disabled(webhook == nil)
            Button("Send Test") { webhook.map(pane.sendTest) }
                .accessibilityIdentifier("webhooks.test")
                .disabled(webhook == nil || pane.isTesting)
            Button("Show Deliveries…") { webhook.map(pane.showDeliveries) }
                .accessibilityIdentifier("webhooks.deliveries")
                .disabled(webhook == nil)
            if let webhook, !webhook.isOn {
                Button("Turn On") { pane.turnOn(webhook) }
                    .accessibilityIdentifier("webhooks.turn-on")
            }
        }
        if let webhook {
            if let test = pane.test, test.id == webhook.id {
                Text(verbatim: test.words).accessibilityIdentifier("webhooks.test.result")
            }
            if let problem = webhook.problem(pane.session.values, now: Date()) {
                ProblemText(problem)
            }
        }
    }
}
