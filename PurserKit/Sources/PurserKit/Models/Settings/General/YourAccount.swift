import Foundation
import Observation

/// The person's own account: whether there is a password, and changing it.
@MainActor @Observable public final class YourAccount {
    /// Nil until it is read.
    public private(set) var hasPassword: Bool?
    public private(set) var email = ""
    public private(set) var problem: ErrorWords?

    @ObservationIgnored private unowned let session: AppSession
    @ObservationIgnored private var watch: Watch?

    public init(session: AppSession) { self.session = session }

    private struct Me: Decodable, Sendable {
        struct User: Decodable, Sendable {
            let email: String
            let hasPassword: Bool

            private enum CodingKeys: String, CodingKey {
                case email
                case hasPassword = "has_password"
            }
        }
        let user: User?
    }

    public func start() {
        guard watch == nil else { return }
        watch = session.reads?.watch(.get("/auth/me"), as: Me.self) { [weak self] in
            switch $0 {
            case .success(let me):
                self?.hasPassword = me.user?.hasPassword
                self?.email = me.user?.email ?? ""
                self?.problem = nil
            case .failure(let error): self?.problem = ErrorWords(error)
            }
        }
    }

    public func stop() { watch = nil }

    private struct Changed: Decodable {
        let sessionsEnded: Int

        private enum CodingKeys: String, CodingKey {
            case sessionsEnded = "sessions_ended"
        }
    }

    /// Changes the password and returns how many other sign-ins that ended. This Mac's has ended
    /// too, so the caller signs in again. Neither password is kept, and no error holds one.
    public func changePassword(from current: String, to new: String) async throws -> Int {
        guard let client = session.client else { throw PurserError.signedOut("") }
        do {
            let answer = try await client.write(
                .json(
                    "POST", "/auth/password",
                    ["current_password": .string(current), "new_password": .string(new)]))
            return try answer.decode(Changed.self).sessionsEnded
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw SettingsProblem.password(error)
        }
    }
}
