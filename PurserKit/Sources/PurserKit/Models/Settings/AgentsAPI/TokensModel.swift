import Foundation
import Observation

/// The API tokens. Their values are never here: `create` hands a new one's to its caller once.
@MainActor @Observable public final class TokensModel {
    /// Nil until they are read.
    public private(set) var tokens: [APIToken]?
    public private(set) var problem: ErrorWords?
    /// Whether those that no longer work are listed too.
    public private(set) var showsExpired = false

    @ObservationIgnored private unowned let session: AppSession
    @ObservationIgnored private var watch: Watch?

    public init(session: AppSession) { self.session = session }

    public func start() {
        if watch == nil { read() }
    }

    public func stop() { watch = nil }

    public func showExpired(_ shows: Bool) {
        guard shows != showsExpired else { return }
        showsExpired = shows
        if watch != nil { read() }
    }

    private func read() {
        let request = APIRequest.get(
            "/tokens", query: [("include_expired", showsExpired ? "true" : "false")])
        watch = session.reads?.watch(request, as: [APIToken].self) { [weak self] in
            switch $0 {
            case .success(let tokens):
                self?.tokens = tokens.filter { $0.kind == "api" }
                self?.problem = nil
            case .failure(let error): self?.problem = ErrorWords(error)
            }
        }
    }

    private struct Created: Decodable {
        let token: String
    }

    /// Creates a token and returns its value, which no read ever gives again.
    public func create(_ new: NewToken, at now: Date = Date()) async throws -> OneTimeToken {
        guard let client = session.client else { throw PurserError.signedOut("") }
        let reads = session.reads
        let answer: Result<APIAnswer, any Error>
        do {
            answer = .success(
                try await client.write(.json("POST", "/tokens", new.body(at: now))))
        } catch { answer = .failure(error) }
        // Signed out meanwhile: neither the token nor a problem is for whoever is at this Mac now.
        guard reads === session.reads else { throw CancellationError() }
        let created = try answer.get()
        reads?.refresh("/tokens")
        return OneTimeToken(value: try created.decode(Created.self).token)
    }

    public func revoke(_ token: APIToken) async throws {
        guard let client = session.client else { throw PurserError.signedOut("") }
        try await client.write(APIRequest(method: "DELETE", path: "/tokens/\(token.id)"))
        // Its subscriptions end with it.
        session.reads?.refresh("/tokens", "/events/subscriptions")
    }
}
