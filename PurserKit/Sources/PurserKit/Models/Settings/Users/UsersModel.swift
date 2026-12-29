import Foundation
import Observation
import PurserAPI

/// The Users pane: who has an account, and what an administrator can do about it. The pane says
/// when it is looked at; nothing is read while it is not.
@MainActor @Observable public final class UsersModel {
    /// Nil until they are read.
    public private(set) var users: [ListedUser]?
    public private(set) var problem: ErrorWords?

    @ObservationIgnored private unowned let session: AppSession
    @ObservationIgnored private var watch: Watch?

    public init(session: AppSession) { self.session = session }

    public func start() {
        guard watch == nil, let reads = session.reads else { return }
        watch = reads.watch(.get("/users"), as: [Components.Schemas.UserOut].self) {
            [weak self] in
            switch $0 {
            case .success(let users):
                self?.users = users.map(ListedUser.init)
                self?.problem = nil
            case .failure(let error): self?.problem = ErrorWords(error)
            }
        }
    }

    public func stop() { watch = nil }

    /// Adds someone, who chooses their own password with the code this answers.
    public func add(email: String, role: ListedUser.Role) async throws -> IssuedCode? {
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let answer = try await write(
                .json(
                    "POST", "/users",
                    [
                        "email": .string(email), "role": .string(role.rawValue),
                        "sso_only": false,
                    ]))
            return IssuedCode(try answer.decode(Components.Schemas.UserCreated.self))
        } catch let error where Self.mayHaveHappened(error) {
            throw LostAnswer.adding(email)
        }
    }

    public func resetPassword(of user: ListedUser) async throws -> IssuedCode {
        do {
            let answer = try await write(.json("POST", "/users/\(user.id)/password-reset", [:]))
            return IssuedCode(
                try answer.decode(Components.Schemas.PasswordResetIssued.self), for: user.email)
        } catch let error where Self.mayHaveHappened(error) {
            throw LostAnswer.resetting(user.email)
        }
    }

    public func unlinkSignOn(of user: ListedUser) async throws {
        _ = try await write(APIRequest(method: "DELETE", path: "/users/\(user.id)/oidc"))
    }

    /// Whether a change may have happened although nothing says so.
    private static func mayHaveHappened(_ error: any Error) -> Bool {
        switch error {
        case PurserError.unreachable, PurserError.unreadable: true
        // Also a proxy's, which gave up waiting for the server.
        case PurserError.refused(let status, _, _, _, _): status >= 500
        default: false
        }
    }

    private func write(_ request: APIRequest) async throws -> APIAnswer {
        guard let client = session.client else { throw PurserError.signedOut("") }
        // Also after a refusal: another administrator may have changed the person.
        defer { session.reads?.refresh("/users") }
        let reads = session.reads
        let answer: Result<APIAnswer, any Error>
        do { answer = .success(try await client.write(request)) } catch { answer = .failure(error) }
        // Signed out meanwhile: neither a code nor a problem is for whoever is at this Mac now.
        guard reads === session.reads else { throw CancellationError() }
        return try answer.get()
    }
}
