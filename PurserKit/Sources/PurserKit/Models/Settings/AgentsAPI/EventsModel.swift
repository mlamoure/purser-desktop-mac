import Foundation
import Observation

/// What agents and webhooks are told, for an administrator.
@MainActor @Observable public final class EventsModel {
    /// Nil until they are read.
    public private(set) var requests: [ReceiverRequest]?
    public private(set) var subscriptions: [EventSubscription]?
    public private(set) var webhooks: [Webhook]?
    public private(set) var types: [EventType] = []
    public private(set) var requestsProblem: ErrorWords?
    public private(set) var subscriptionsProblem: ErrorWords?
    public private(set) var webhooksProblem: ErrorWords?

    @ObservationIgnored private unowned let session: AppSession
    @ObservationIgnored private var watches: [Watch] = []

    public init(session: AppSession) { self.session = session }

    public var waiting: [ReceiverRequest] { (requests ?? []).filter(\.isWaiting) }
    public var dismissed: [ReceiverRequest] { (requests ?? []).filter { !$0.isWaiting } }

    public func start() {
        guard watches.isEmpty, let reads = session.reads else { return }
        watches = [
            reads.watch(
                .get("/events/callback-requests", query: [("include_dismissed", "true")]),
                as: [ReceiverRequest].self
            ) { [weak self] in
                self?.take($0, into: \.requests, problem: \.requestsProblem)
            },
            reads.watch(.get("/events/subscriptions"), as: [EventSubscription].self) {
                [weak self] in
                self?.take($0, into: \.subscriptions, problem: \.subscriptionsProblem)
            },
            reads.watch(.get("/webhooks"), as: [Webhook].self) { [weak self] in
                self?.take($0, into: \.webhooks, problem: \.webhooksProblem)
            },
            reads.watch(.get("/webhooks/event-types"), as: [EventType].self) { [weak self] in
                if let types = try? $0.get() { self?.types = types }
            },
        ]
    }

    public func stop() { watches = [] }

    private func take<T>(
        _ result: Result<T, PurserError>, into place: ReferenceWritableKeyPath<EventsModel, T?>,
        problem: ReferenceWritableKeyPath<EventsModel, ErrorWords?>
    ) {
        switch result {
        case .success(let value):
            self[keyPath: place] = value
            self[keyPath: problem] = nil
        case .failure(let error): self[keyPath: problem] = ErrorWords(error)
        }
    }

    // MARK: Agents' receivers

    /// Adds its address to the allowed ones.
    public func allow(_ request: ReceiverRequest) async throws {
        try await write(
            APIRequest(method: "POST", path: "/events/callback-requests/\(request.id)/approve"))
        session.reads?.refresh("/events/callback-requests", "/config")
    }

    public func dismiss(_ request: ReceiverRequest) async throws {
        try await write(
            APIRequest(method: "DELETE", path: "/events/callback-requests/\(request.id)"))
        session.reads?.refresh("/events/callback-requests")
    }

    /// Ends an agent's subscription, and its receiver is told.
    public func end(_ subscription: EventSubscription) async throws {
        try await write(
            APIRequest(method: "DELETE", path: "/events/subscriptions/\(subscription.id)"))
        session.reads?.refresh("/events/subscriptions")
    }

    /// The allowed addresses, from the text of their field.
    public static func origins(_ text: String) throws -> SettingChange {
        .callbackOrigins(try Receiver.origins(text))
    }

    // MARK: Webhooks

    /// Adds or changes a webhook. No error holds a secret of the draft.
    public func save(_ draft: WebhookDraft) async throws {
        let body = try draft.body()
        do {
            try await write(
                draft.original.map { .json("PATCH", "/webhooks/\($0.id)", body) }
                    ?? .json("POST", "/webhooks", body))
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw SettingsProblem.write(error, hiding: draft.secrets)
        }
        session.reads?.refresh("/webhooks")
    }

    /// Off stops the deliveries and keeps the webhook, which can be turned on again.
    public func turn(_ webhook: Webhook, on isOn: Bool) async throws {
        try await write(
            isOn
                ? .json("PATCH", "/webhooks/\(webhook.id)", ["active": true])
                : APIRequest(method: "DELETE", path: "/webhooks/\(webhook.id)"))
        session.reads?.refresh("/webhooks")
    }

    public func test(_ webhook: Webhook) async throws -> WebhookTest {
        let answer = try await write(
            APIRequest(method: "POST", path: "/webhooks/\(webhook.id)/test"))
        session.reads?.refresh("/webhooks")
        return try answer.decode(WebhookTest.self)
    }

    /// The latest deliveries, for as long as the caller keeps the watch.
    public func deliveries(
        of webhook: Webhook,
        _ onValue: @escaping @MainActor (Result<[WebhookDelivery], PurserError>) -> Void
    ) -> Watch? {
        session.reads?.watch(
            .get("/webhooks/\(webhook.id)/deliveries"), as: [WebhookDelivery].self, onValue)
    }

    @discardableResult
    private func write(_ request: APIRequest) async throws -> APIAnswer {
        guard let client = session.client else { throw PurserError.signedOut("") }
        return try await client.write(request)
    }
}
