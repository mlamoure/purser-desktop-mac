import Foundation

/// The names a payee field offers while it is typed in. A name that is not among them is always
/// allowed.
@MainActor public final class PayeeCompletion {
    /// How long typing has to rest, and how many names are shown: the web's.
    static let pause = Duration.milliseconds(150)
    public static let limit = 8

    private let account: String?
    private let client: PurserClient
    private let pause: Duration
    private var reading: Task<Void, Never>?

    /// With an account a name comes with the category it usually has there.
    public convenience init(account: String?, client: PurserClient) {
        self.init(account: account, client: client, pause: Self.pause)
    }

    init(account: String?, client: PurserClient, pause: Duration) {
        self.account = account
        self.client = client
        self.pause = pause
    }

    isolated deinit { reading?.cancel() }

    /// Calls `found` with the names for the text, unless another text was typed meanwhile: an
    /// answer to an older one comes too late.
    public func type(_ text: String, found: @escaping @MainActor ([PayeeChoice]) -> Void) {
        reading?.cancel()
        let sought = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sought.isEmpty else { return found([]) }
        reading = Task { [client, account, pause] in
            try? await Task.sleep(for: pause)
            if Task.isCancelled { return }
            var query = [("q", sought), ("limit", "\(Self.limit)")]
            if let account { query.append(("account", account)) }
            // Without an answer the field is a plain text field.
            let names = try? await client.get(
                .get("/payees", query: query), as: PayeeChoices.self)
            if Task.isCancelled { return }
            found(Array((names?.items ?? []).prefix(Self.limit)))
        }
    }

    /// The person is done with the field: what is still on its way is not shown.
    public func close() {
        reading?.cancel()
        reading = nil
    }
}
