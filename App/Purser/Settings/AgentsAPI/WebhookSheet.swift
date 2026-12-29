import PurserKit
import SwiftUI

/// Adds or edits a webhook. What is secret starts empty, and left empty it keeps what is stored.
struct WebhookSheet: View {
    let model: EventsModel
    @State var draft: WebhookDraft

    private var isNew: Bool { draft.original == nil }

    private var title: String {
        guard isNew else { return "Edit Webhook" }
        return draft.kind == .openClaw ? "Add a Webhook for OpenClaw" : "Add a Webhook"
    }

    var body: some View {
        FormSheet(
            title: title, action: isNew ? "Add" : "Save", isReady: { _ in !draft.isBlocked },
            save: { try await model.save(draft) }
        ) {
            ScrollView {
                Form {
                    switch draft.kind {
                    case .generic: receiver
                    case .openClaw: gateway
                    }
                    warnings
                    Divider().padding(.vertical, 6)
                    events
                    Divider().padding(.vertical, 6)
                    filters
                }
                .formStyle(.columns)
                // Room for the scroller, and for the ring around the first and last field.
                .padding(.trailing, 14)
                .padding(.vertical, 4)
            }
            .frame(height: 460)
        }
        .helpTopic(.agent)
        .environment(\.settingHelpWidth, 400)
        .frame(width: 710)
    }

    // MARK: Where it goes

    @ViewBuilder private var receiver: some View {
        field(
            "Address", $draft.url, "url", prompt: "https://receiver.example.com/hook", width: 340)
        secret(
            "Signing secret (optional)", $draft.secret, "secret",
            help: draft.original?.hasSecret == true
                ? WebhookWords.keepHelp : WebhookWords.secretHelp,
            removal: draft.original?.hasSecret == true
                ? ("Remove the secret", $draft.removesSecret) : nil)
        field("Header name (optional)", $draft.headerName, "header-name")
        secret(
            "Header value (optional)", $draft.headerValue, "header-value",
            help: draft.original?.hasHeader == true
                ? WebhookWords.keepHelp : WebhookWords.headerHelp,
            removal: draft.original?.hasHeader == true
                ? ("Remove the header", $draft.removesHeader) : nil)
    }

    @ViewBuilder private var gateway: some View {
        field(
            "Gateway address", $draft.url, "url", prompt: "https://openclaw.example.com",
            help: WebhookWords.gatewayHelp, width: 340)
        secret(
            "Hook token", $draft.token, "token",
            help: isNew ? WebhookWords.tokenHelp : WebhookWords.keepHelp, removal: nil)
        field("Agent (optional)", $draft.agent, "agent", prompt: "my-agent")
        field(
            "Instruction (optional)", $draft.instruction, "instruction",
            prompt: "Tell me the amount and date.", width: 340)
        field(
            "Deliver to channel (optional)", $draft.channel, "channel",
            help: WebhookWords.recipientHelp)
        field("Recipient (optional)", $draft.to, "to")
    }

    @ViewBuilder private var warnings: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingHelp(WebhookWords.httpWarning)
            if let moved = draft.movedWarning {
                ProblemText(moved).accessibilityIdentifier("webhook.moved")
            }
            if let unreadable = draft.unreadable {
                Toggle(isOn: $draft.enteredAgain) {
                    Text(verbatim: unreadable).foregroundStyle(.readableRed).fixedSize(
                        horizontal: false, vertical: true)
                }
                .accessibilityIdentifier("webhook.entered-again")
            }
        }
    }

    // MARK: What is sent

    @ViewBuilder private var events: some View {
        SettingRow(label: "Events") {
            if draft.kind == .generic {
                Toggle("All events", isOn: $draft.allEvents)
                    .accessibilityIdentifier("webhook.all-events")
            } else {
                Text(verbatim: draft.charge(model.types))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("webhook.charge")
            }
            if !draft.allEvents || draft.kind == .openClaw {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(model.types) { type in
                            Toggle(isOn: sends(type.type)) {
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Text(verbatim: type.type)
                                    Text(verbatim: type.words).font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityIdentifier("webhook.event.\(type.type)")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Events")
                }
                .frame(height: 150)
                .border(Color(nsColor: .separatorColor))
            }
        }
    }

    private func sends(_ type: String) -> Binding<Bool> {
        Binding {
            draft.events.contains(type)
        } set: {
            if $0 { draft.events.insert(type) } else { draft.events.remove(type) }
        }
    }

    @ViewBuilder private var filters: some View {
        VStack(alignment: .leading, spacing: 4) {
            PaneHeading("Only events that match (optional)")
            SettingHelp(WebhookWords.filtersHelp)
        }
        field("Account", $draft.account, "account", prompt: "assets.checking")
        field("Category", $draft.category, "category", prompt: "expenses.dining")
        SettingRow(label: "Direction", help: WebhookWords.directionHelp) {
            Picker("Direction", selection: $draft.direction) {
                Text("Either").tag("")
                Text("Money in").tag("in")
                Text("Money out").tag("out")
            }
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier("webhook.direction")
        }
        field("At least", $draft.least, "least", prompt: "100.00", width: 110)
        field("At most", $draft.most, "most", width: 110)
        field(
            "Payee or description contains", $draft.text, "text", prompt: "refund, payroll",
            help: WebhookWords.textHelp)
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: $draft.includesCorrections) {
                Text(WebhookWords.corrections).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityIdentifier("webhook.corrections")
            SettingHelp(WebhookWords.correctionsHelp).padding(.leading, 20)
        }
    }

    // MARK: Fields

    private func field(
        _ label: String, _ text: Binding<String>, _ id: String, prompt: String = "",
        help: String? = nil, width: CGFloat = 240
    ) -> some View {
        SettingRow(label: label, help: help) {
            TextField("", text: text, prompt: Text(prompt))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .frame(width: width)
                .accessibilityLabel(label)
                .accessibilityIdentifier("webhook.\(id)")
        }
    }

    /// Typing a new one takes back a removal, and removing takes back what was typed.
    private func secret(
        _ label: String, _ text: Binding<String>, _ id: String, help: String,
        removal: (title: String, isOn: Binding<Bool>)?
    ) -> some View {
        SettingRow(label: label, help: help) {
            SecureField("", text: text)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .frame(width: 240)
                .accessibilityLabel(label)
                .accessibilityIdentifier("webhook.\(id)")
                .onChange(of: text.wrappedValue) { _, new in
                    if !new.isEmpty { removal?.isOn.wrappedValue = false }
                }
            if let removal {
                Toggle(removal.title, isOn: removal.isOn)
                    .accessibilityIdentifier("webhook.\(id).remove")
                    .onChange(of: removal.isOn.wrappedValue) { _, removes in
                        if removes { text.wrappedValue = "" }
                    }
            }
        }
    }
}
