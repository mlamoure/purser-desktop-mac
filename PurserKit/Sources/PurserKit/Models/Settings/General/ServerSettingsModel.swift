import Foundation
import Observation

/// The server's settings for a pane: what they are, and changing one at a time. The pane says when
/// it is looked at; nothing is read while it is not.
@MainActor @Observable public final class ServerSettingsModel {
    /// Nil until they are read.
    public private(set) var settings: ServerSettings?
    public private(set) var problem: ErrorWords?
    /// How Purser is reached.
    public private(set) var network: NetworkReach?
    public private(set) var networkProblem: ErrorWords?

    @ObservationIgnored private unowned let session: AppSession
    @ObservationIgnored private var watches: [Watch] = []

    public init(session: AppSession) { self.session = session }

    public func start() {
        guard watches.isEmpty, let reads = session.reads else { return }
        watches = [
            reads.watch(.get("/config"), as: ServerSettings.self) { [weak self] in
                self?.take($0)
            },
            reads.watch(.get("/config/network"), as: NetworkReach.self) { [weak self] in
                switch $0 {
                case .success(let network):
                    self?.network = network
                    self?.networkProblem = nil
                case .failure(let error): self?.networkProblem = ErrorWords(error)
                }
            },
        ]
    }

    public func stop() { watches = [] }

    private func take(_ result: Result<ServerSettings, PurserError>) {
        switch result {
        case .success(let new):
            settings = new
            problem = nil
        case .failure(let error): problem = ErrorWords(error)
        }
    }

    /// Sends one setting. Throws what the server says against it, and then nothing has changed.
    public func apply(_ change: SettingChange) async throws {
        guard let client = session.client, let reads = session.reads else {
            throw PurserError.signedOut("")
        }
        do {
            let answer = try await client.write(.json("PUT", "/config", change.body))
            settings = try answer.decode(ServerSettings.self)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw SettingsProblem.setting(error)
        }
        reads.refresh("/config")
        switch change {
        case .timeZone, .schedules:
            // Both move what other pages list, and the zone also what day it is.
            reads.refreshAll()
        case .attention: reads.refresh("/attention/summary")
        default: break
        }
    }
}
