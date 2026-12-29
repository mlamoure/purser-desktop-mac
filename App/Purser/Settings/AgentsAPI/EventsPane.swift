import AppKit
import PurserKit
import SwiftUI

/// Agents & API › Events: the addresses agents asked for, their subscriptions, and the webhooks an
/// administrator set up.
@MainActor @Observable final class EventsPane {
    @ObservationIgnored let session: AppSession
    @ObservationIgnored let model: EventsModel
    @ObservationIgnored let requests: PaneTable<ReceiverRequest>
    @ObservationIgnored let subscriptions: PaneTable<EventSubscription>
    @ObservationIgnored let webhooks: PaneTable<Webhook>
    @ObservationIgnored private let place: PanePlace
    /// What the last test of a webhook came to.
    private(set) var test: (id: String, words: String)?
    private(set) var isTesting = false

    init(session: AppSession, place: PanePlace) {
        self.session = session
        self.place = place
        model = EventsModel(session: session)
        requests = PaneTable(
            name: "receivers", label: "Agents' requests", defaults: session.preferences,
            columns: Self.requestColumns(session),
            words: ("request", "requests"), empty: "", linesPerRow: 2)
        subscriptions = PaneTable(
            name: "subscriptions", label: "Agents' subscriptions", defaults: session.preferences,
            columns: Self.subscriptionColumns(session),
            words: ("subscription", "subscriptions"), empty: EventWords.noSubscriptions,
            linesPerRow: 2)
        webhooks = PaneTable(
            name: "webhooks", label: "Webhooks", defaults: session.preferences,
            columns: Self.webhookColumns(session),
            words: ("webhook", "webhooks"), empty: EventWords.noWebhooks, linesPerRow: 2)
        setUp()
    }

    private func setUp() {
        // Dismissing asks nothing: a dismissed address can still be allowed.
        requests.onDelete = { [weak self] in self?.dismiss($0) }
        requests.canDelete = { $0.isWaiting }
        requests.table.rowMenu = { [weak self] in
            guard let request = $0.first else { return nil }
            let menu = NSMenu()
            menu.addItem(PaneMenuItem("Allow…") { self?.allow(request) })
            if request.isWaiting {
                menu.addItem(PaneMenuItem("Dismiss") { self?.dismiss(request) })
            }
            return menu
        }
        subscriptions.onDelete = { [weak self] in self?.end($0) }
        subscriptions.table.rowMenu = { [weak self] in
            guard let subscription = $0.first else { return nil }
            let menu = NSMenu()
            menu.addItem(PaneMenuItem("End…") { self?.end(subscription) })
            return menu
        }
        webhooks.onDelete = { [weak self] in self?.turnOff($0) }
        webhooks.canDelete = { $0.isOn }
        webhooks.table.onOpen = { [weak self] in self?.edit($0) }
        webhooks.table.rowMenu = { [weak self] in
            guard let self, let webhook = $0.first else { return nil }
            let menu = NSMenu()
            for (title, act) in commands(for: webhook) {
                menu.addItem(PaneMenuItem(title, act: act))
            }
            return menu
        }
    }

    // MARK: Columns

    private static func when(_ date: Date?, _ session: AppSession) -> String {
        date.map { session.values.time($0, now: Date()) } ?? ""
    }

    private static func requestColumns(_ session: AppSession) -> [TableColumn<ReceiverRequest>] {
        var address = TableColumn<ReceiverRequest>("address", "Address") {
            CellContent(
                $0.origin, secondary: $0.asked(session.values, now: Date()), copyText: $0.origin,
                help: $0.origin)
        }
        address.width = 390
        return [
            address, TableColumn("token", "Token") { CellContent($0.token) },
            TableColumn("state", "State") {
                CellContent($0.isWaiting ? "waiting for you" : "dismissed")
            },
        ]
    }

    private static func subscriptionColumns(
        _ session: AppSession
    ) -> [TableColumn<EventSubscription>] {
        var origin = TableColumn<EventSubscription>("origin", "Delivers To", sortable: true) {
            CellContent($0.origin, help: $0.origin)
        }
        origin.width = 180
        var renew = TableColumn<EventSubscription>(
            "renew", "Renew By", kind: .date, sortable: true
        ) {
            CellContent(when($0.renewBy, session), copyText: $0.renewBy.ISO8601Format())
        }
        renew.width = 135
        return [
            TableColumn("event", "Event", sortable: true) {
                CellContent($0.event, secondary: $0.details, help: $0.details)
            },
            TableColumn("token", "Token", sortable: true) { CellContent($0.token) }, origin,
            renew,
            TableColumn("last", "Last Delivery") {
                let problem = $0.problem(session.values, now: Date())
                return CellContent(
                    $0.delivered(session.values, now: Date()), secondary: problem,
                    color: problem == nil ? nil : .readableRed, help: problem)
            },
        ]
    }

    private static func webhookColumns(_ session: AppSession) -> [TableColumn<Webhook>] {
        var url = TableColumn<Webhook>("address", "Address", sortable: true) {
            CellContent($0.url, secondary: $0.facts, copyText: $0.url, help: $0.facts)
        }
        url.width = 300
        var events = TableColumn<Webhook>("events", "Events") {
            let all = [$0.events, $0.only].compactMap(\.self).joined(separator: "\n")
            return CellContent($0.events, secondary: $0.only, help: all)
        }
        events.width = 220
        return [
            url,
            TableColumn("kind", "Kind", sortable: true) {
                CellContent(session.values.choice(.webhookKind, $0.kind.rawValue))
            }, events,
            TableColumn("state", "State", sortable: true) {
                let problem = $0.problem(session.values, now: Date())
                guard $0.isOn else { return CellContent("off", color: .secondaryLabelColor) }
                return problem == nil
                    ? CellContent("on") : CellContent("failing", color: .readableRed, help: problem)
            },
        ]
    }

    // MARK: Agents' receivers

    private func run(_ failed: String, _ work: @escaping () async throws -> Void) {
        guard let window = place.window else { return }
        Task {
            do { try await work() } catch is CancellationError {} catch {
                Alerts.show(error, title: failed, in: window)
            }
        }
    }

    func allow(_ request: ReceiverRequest) {
        guard let window = place.window else { return }
        run("Could not allow it") { [model] in
            guard
                await Alerts.confirm(
                    request.allowQuestion, detail: request.allowDetail, action: "Allow",
                    undoable: false, in: window)
            else { return }
            try await model.allow(request)
        }
    }

    func dismiss(_ request: ReceiverRequest) {
        run("Could not dismiss it") { [model] in try await model.dismiss(request) }
    }

    func end(_ subscription: EventSubscription) {
        guard let window = place.window else { return }
        run("Could not end it") { [model] in
            guard
                await Alerts.confirm(
                    subscription.endQuestion, detail: EventWords.endConsequence, action: "End",
                    undoable: false, in: window)
            else { return }
            try await model.end(subscription)
        }
    }

    // MARK: Webhooks

    /// Everything a webhook offers, for its context menu and the menu under the table.
    func commands(for webhook: Webhook) -> [(title: String, act: () -> Void)] {
        [
            ("Edit…", { [weak self] in self?.edit(webhook) }),
            ("Send Test", { [weak self] in self?.sendTest(webhook) }),
            ("Show Deliveries…", { [weak self] in self?.showDeliveries(webhook) }),
            webhook.isOn
                ? ("Turn Off…", { [weak self] in self?.turnOff(webhook) })
                : ("Turn On", { [weak self] in self?.turnOn(webhook) }),
        ]
    }

    func add(_ kind: Webhook.Kind) { open(WebhookDraft(new: kind)) }

    func edit(_ webhook: Webhook) { open(WebhookDraft(editing: webhook)) }

    private func open(_ draft: WebhookDraft) {
        guard let window = place.window else { return }
        WebhookSheet(model: model, draft: draft).presentPrivately("Webhook", in: window)
    }

    func sendTest(_ webhook: Webhook) {
        guard !isTesting else { return }
        isTesting = true
        test = nil
        run("Could not send a test") { [weak self] in
            defer { self?.isTesting = false }
            guard let said = try await self?.model.test(webhook).words else { return }
            self?.test = (webhook.id, said)
            AccessibilityNotification.Announcement(said).post()
        }
    }

    func showDeliveries(_ webhook: Webhook) {
        guard let window = place.window else { return }
        DeliveriesSheet(pane: DeliveriesPane(webhook, model: model, session: session))
            .present("Recent Deliveries", in: window)
    }

    /// The server keeps a webhook that is off, and it can be turned on again.
    func turnOff(_ webhook: Webhook) {
        guard let window = place.window else { return }
        run("Could not turn it off") { [model] in
            guard
                await Alerts.confirm(
                    "Turn off the webhook to \(webhook.url)?",
                    detail: "Nothing is sent to it until you turn it on again.",
                    action: "Turn Off", undoable: true, in: window)
            else { return }
            try await model.turn(webhook, on: false)
        }
    }

    func turnOn(_ webhook: Webhook) {
        run("Could not turn it on") { [model] in try await model.turn(webhook, on: true) }
    }
}
