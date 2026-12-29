import Foundation
import Observation

/// What the menus must know of every account at once, hidden and closed ones too: a menu cannot wait
/// for the server when it opens. A sheet reads its account anew.
@MainActor @Observable public final class AccountFacts {
    private var accounts: [String: AccountSettings] = [:]
    /// What the last change of an account did, for its page: "Reconciled to $1,810.00 as of …".
    private var said: [String: String] = [:]

    @ObservationIgnored private weak var session: AppSession?
    @ObservationIgnored private weak var reads: Reads?
    @ObservationIgnored private var watch: Watch?

    private static let all = NSMapTable<AppSession, AccountFacts>.weakToStrongObjects()

    /// One for each session, whatever windows it has.
    public static func of(_ session: AppSession) -> AccountFacts {
        if let facts = all.object(forKey: session) { return facts }
        let facts = AccountFacts(session)
        all.setObject(facts, forKey: session)
        return facts
    }

    private init(_ session: AppSession) { self.session = session }

    /// Begins to read, or begins again after another sign-in.
    public func start() {
        guard let now = session?.reads, now !== reads else { return }
        reads = now
        accounts = [:]
        said = [:]
        let request = APIRequest.get(
            "/accounts", query: [("include_hidden", "true"), ("include_closed", "true")])
        watch = now.watch(request, as: [AccountSettings].self) { [weak self] answer in
            guard case .success(let list) = answer else { return }
            self?.accounts = Dictionary(list.map { ($0.id, $0) }) { $1 }
        }
    }

    public func account(_ id: String) -> AccountSettings? { accounts[id] }

    /// Whether the person may do this with the account now.
    public func offers(_ option: AccountOption, on id: String) -> Bool {
        guard let session, let person = session.person, person.canWrite, session.reads === reads
        else { return false }
        return accounts[id]?.offers(option, isAdministrator: person.isAdministrator) == true
    }

    public func result(of account: String) -> String? { said[account] }
    public func say(_ words: String?, of account: String) { said[account] = words }
}
