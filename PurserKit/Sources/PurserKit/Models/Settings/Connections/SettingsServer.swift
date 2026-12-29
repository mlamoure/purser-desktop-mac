import Foundation

/// How the Settings panes read and write: any JSON, because a newer server may add a provider, a
/// state or a basis that the generated types would refuse. After a write everything on screen is
/// read again, also after one that failed: the server may have done a part of it.
@MainActor struct SettingsServer {
    let client: PurserClient
    let reads: Reads
    /// What the person who is signed in may do.
    var isAdministrator = true
    var canWrite = true
    fileprivate let currentValues: () -> Values

    init(client: PurserClient, reads: Reads, values: @escaping () -> Values) {
        self.client = client
        self.reads = reads
        currentValues = values
    }

    /// Nil without a server.
    init?(_ session: AppSession) {
        guard let client = session.client, let reads = session.reads else { return nil }
        self.init(client: client, reads: reads) { [weak session] in
            session?.values
                ?? Values(locale: .autoupdatingCurrent, timeZone: .autoupdatingCurrent)
        }
        isAdministrator = session.person?.isAdministrator ?? false
        canWrite = session.person?.canWrite ?? false
    }

    var values: Values { currentValues() }

    @discardableResult
    func write(_ request: APIRequest) async throws -> JSONValue {
        defer { reads.refreshAll() }
        return try await ask(request)
    }

    /// Asks without changing anything: a test of a key, a provider's models.
    func ask(_ request: APIRequest) async throws -> JSONValue {
        let answer = try await client.write(request)
        // A delete answers with nothing.
        return answer.body.isEmpty ? .null : try answer.decode(JSONValue.self)
    }

    /// Does what sends `secrets`. The server's text can repeat what it was sent, so what went
    /// wrong is said without them.
    @discardableResult
    func hiding<T>(_ secrets: [String], _ send: () async throws -> T) async throws -> T {
        do { return try await send() } catch is CancellationError {
            throw CancellationError()
        } catch  where secrets.contains(where: { !$0.isEmpty }) {
            throw SettingsProblem.write(error, hiding: secrets)
        }
    }

    func watch(
        _ path: String, query: [(String, String)] = [],
        _ show: @escaping @MainActor (Result<JSONValue, PurserError>) -> Void
    ) -> Watch {
        reads.watch(.get(path, query: query), as: JSONValue.self, show)
    }
}

extension String {
    /// The text with a mark where it repeats a secret.
    func hiding(_ secret: String) -> String {
        secret.isEmpty ? self : replacing(secret, with: "•••")
    }
}
