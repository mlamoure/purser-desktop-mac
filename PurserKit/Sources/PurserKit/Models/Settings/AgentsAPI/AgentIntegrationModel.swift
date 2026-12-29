import Foundation
import Observation

/// How the agent shows in Purser. A member reads it; an administrator changes it.
@MainActor @Observable public final class AgentIntegrationModel {
    /// Nil until it is read.
    public private(set) var integration: AgentIntegration?
    public private(set) var problem: ErrorWords?

    @ObservationIgnored private unowned let session: AppSession
    @ObservationIgnored private var watch: Watch?

    public init(session: AppSession) { self.session = session }

    public func start() {
        guard watch == nil else { return }
        watch = session.reads?.watch(.get("/config/agent-ui"), as: AgentIntegration.self) {
            [weak self] in
            switch $0 {
            case .success(let integration):
                self?.integration = integration
                self?.problem = nil
            case .failure(let error): self?.problem = ErrorWords(error)
            }
        }
    }

    public func stop() { watch = nil }

    /// `/config` answers a change with every setting, the agent's among them.
    private struct Changed: Decodable {
        let values: AgentIntegration
    }

    /// Sends one change. Throws why it is not sent, or what the server says against it.
    public func apply(_ change: AgentIntegration.Change) async throws {
        guard let client = session.client, let integration else { return }
        guard let body = try integration.body(change) else { return }
        do {
            let answer = try await client.write(.json("PUT", "/config", body))
            self.integration = try answer.decode(Changed.self).values
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw SettingsProblem.setting(error)
        }
        session.reads?.refresh("/config", "/config/agent-ui", "/agent-requests/summary")
    }

    /// `Last heard from 5 minutes ago, with the token my-agent. …`
    public func heard(now: Date) -> String {
        guard let agent = session.agent.summary?.agent, let heard = agent.lastHeardAt else {
            return "No agent has connected yet."
        }
        let token = agent.tokenName.map { ", with the token \($0)" } ?? ""
        return "Last heard from \(session.values.relative(heard, now: now))\(token). Your agent "
            + "connects when it runs; nothing here keeps it connected."
    }
}
