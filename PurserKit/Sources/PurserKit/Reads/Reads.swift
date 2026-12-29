import Foundation
import Observation

/// The app's reads. A page watches the requests it shows and gets each answer now and whenever it
/// changes. One `Reads` serves every window of a sign-in, so equal requests are read once.
///
///     accounts = reads.watch(.get("/accounts"), as: [Account].self) { [weak self] result in
///         self?.show(result)
///     }
///
/// The page keeps the `Watch`; without it nothing arrives. The closure must not keep the page.
@MainActor @Observable public final class Reads {
    public private(set) var status = LiveStatus.off

    @ObservationIgnored private let driver: LiveDriver
    @ObservationIgnored private let hasSocket: Bool
    @ObservationIgnored private var work: [Task<Void, Never>] = []
    @ObservationIgnored private var shared: [APIRequest: SharedRead] = [:]
    @ObservationIgnored private var listeners: [Int: Listener] = [:]
    @ObservationIgnored private var serial = 0
    @ObservationIgnored private var isStopped = false
    @ObservationIgnored private var agent: Watch?
    /// Until the server has said it, the web's word for an agent without a name.
    @ObservationIgnored private(set) var agentName = "Agent"

    private struct Listener {
        let handler: @MainActor (ChangeNotice) -> Void
        var isPaused = false
    }

    /// Without a `socket` every read is repeated every 30 seconds.
    public convenience init(backend: any PurserBackend, socket: LiveSocket?) {
        self.init(backend: backend, socket: socket, clock: .continuous)
    }

    init(backend: any PurserBackend, socket: LiveSocket?, clock: any Clock<Duration>) {
        driver = LiveDriver(backend: backend, socket: socket, clock: clock)
        hasSocket = socket != nil
        Timing.posts.emitEvent("Signed In")
        work = [
            Task { [driver] in await driver.run() },
            Task { [weak self, events = driver.events] in
                for await event in events { self?.take(event) }
            },
        ]
    }

    isolated deinit { stop() }

    // MARK: Watching

    /// Reads `request` and calls `onValue` with the answer, now and whenever it changes. After a
    /// failure the last value is still the one to show; the next answer clears the failure.
    public func watch<T: Decodable & Sendable>(
        _ request: APIRequest, as type: T.Type,
        _ onValue: @escaping @MainActor (Result<T, PurserError>) -> Void
    ) -> Watch {
        let request = request.inOrder
        serial += 1
        let id = serial
        let watcher = Watcher { outcome in
            let result: Result<T, PurserError> =
                switch outcome {
                case .reading(let reading): await reading.result(as: type)
                case .failure(let error): .failure(error)
                }
            return { onValue(result) }
        }
        let read: SharedRead
        if let existing = shared[request] {
            read = existing
            for outcome in read.current { watcher.take(outcome) }
        } else {
            read = SharedRead(id: "r\(id)")
            shared[request] = read
            driver.order(.subscribe(id: read.id, request))
        }
        read.watchers[id] = watcher
        update(read)
        return Watch { [weak self] step in
            switch step {
            case .pause: watcher.isPaused = true
            case .resume: watcher.isPaused = false
            case .cancel:
                watcher.cancel()
                read.watchers[id] = nil
            }
            self?.update(read, of: request)
        }
    }

    /// Calls `handler` with every notice of changed rows. There are none without a live socket.
    public func onChange(_ handler: @escaping @MainActor (ChangeNotice) -> Void) -> Watch {
        serial += 1
        let id = serial
        listeners[id] = Listener(handler: handler)
        // A notice only says that an agent wrote. The name comes from here.
        if hasSocket, agent == nil {
            struct Summary: Decodable, Sendable {
                struct Agent: Decodable, Sendable {
                    let name: String
                }
                let agent: Agent
            }
            agent = watch(.get("/agent-requests/summary"), as: Summary.self) { [weak self] in
                if let name = try? $0.get().agent.name, !name.isEmpty { self?.agentName = name }
            }
        }
        return Watch { [weak self] step in
            switch step {
            case .pause: self?.listeners[id]?.isPaused = true
            case .resume: self?.listeners[id]?.isPaused = false
            case .cancel: self?.listeners[id] = nil
            }
        }
    }

    /// Reads these paths again now, whatever their query: call it after the person's own write. Only
    /// an answer that differs arrives.
    public func refresh(_ paths: String...) { driver.order(.refresh(paths: paths)) }

    /// Reads everything again that somebody looks at: after a sync there is no telling what changed.
    func refreshAll() { driver.order(.refresh(paths: Set(shared.keys.map(\.path)).sorted())) }

    /// Closes the socket and stops every read, for good. Sign-out calls it.
    public func stop() {
        isStopped = true
        for task in work { task.cancel() }
        for watcher in shared.values.flatMap(\.watchers.values) { watcher.cancel() }
        shared = [:]
        listeners = [:]
        agent = nil
        status = .off
    }

    /// Reads while somebody looks at it, waits while nobody does, and ends with the last watch.
    private func update(_ read: SharedRead, of request: APIRequest? = nil) {
        if read.watchers.isEmpty {
            guard let request, shared[request] === read else { return }
            shared[request] = nil
            driver.order(.unsubscribe(id: read.id))
            return
        }
        let isPaused = read.watchers.values.allSatisfy(\.isPaused)
        if isPaused == read.isPaused { return }
        read.isPaused = isPaused
        driver.order(isPaused ? .pause(id: read.id) : .resume(id: read.id))
    }

    // MARK: Answers

    func take(_ event: LiveDriver.Event) {
        // One that was on its way when it stopped.
        if isStopped { return }
        switch event {
        case .status(let new): status = new
        case .answer(let id, let reading): find(id)?.take(reading)
        case .unchanged(let id): find(id)?.isCurrent()
        case .failed(let id, let error): find(id)?.take(error)
        case .changed(let changed):
            let notice = ChangeNotice(
                rows: changed.rows, agentName: changed.isByAgent ? agentName : nil,
                isBulk: changed.isBulk)
            for listener in listeners.values where !listener.isPaused { listener.handler(notice) }
        }
    }

    private func find(_ id: String) -> SharedRead? { shared.values.first { $0.id == id } }
}

extension APIRequest {
    /// The query by name, so that two pages that write it in another order share one read. Values
    /// of one name keep their order, which the server may care about.
    fileprivate var inOrder: APIRequest {
        let items = query.enumerated().sorted { one, other in
            (one.element.name, one.offset) < (other.element.name, other.offset)
        }
        return APIRequest(
            method: method, path: path,
            query: items.map { ($0.element.name, $0.element.value ?? "") }, body: body)
    }
}
