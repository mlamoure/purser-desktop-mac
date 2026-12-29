import Foundation
import os

/// Keeps the app's reads current: over the live socket while it is open, over REST when it is not.
///
/// It owns the socket from connecting to closing, tells the server each new token, connects again
/// after a loss, and reads over REST what the socket refuses. `Reads` gives it orders and hears its
/// events.
actor LiveDriver {
    enum Order: Sendable {
        case subscribe(id: String, APIRequest)
        case pause(id: String)
        case resume(id: String)
        case unsubscribe(id: String)
        /// Reads these paths again now, whatever their query.
        case refresh(paths: [String])
    }

    enum Event: Equatable, Sendable {
        case status(LiveStatus)
        case answer(id: String, Reading)
        /// The copy the app has is current.
        case unchanged(id: String)
        /// There was no answer.
        case failed(id: String, PurserError)
        case changed(ServerFrame.Changed)
    }

    /// Why a socket is gone.
    private enum End {
        case signedOut
        /// The Mac woke up or changed networks.
        case disrupted
        /// Answered with this status instead of being opened.
        case refused(Int)
        /// Closed with a code, or lost.
        case closed(Int?)
    }

    /// Which reads REST has taken over because the socket is not open.
    private enum Fallback: Int {
        case none
        /// Those whose pages have nothing to show.
        case empty
        case all
    }

    private struct Connection {
        let arrivals: AsyncStream<String>.Continuation
        let departures: AsyncStream<String>.Continuation
        /// The generation of the token the server was last given.
        var generation = 0
        /// The server has not answered the last `auth` frame yet.
        var awaitsReady = false
        /// Runs while another `auth` frame would come too soon.
        var spacing: Task<Void, Never>?
        /// Waits for `spacing`.
        var next: Credential?
        var renewal: Task<Void, Never>?
    }

    private struct RESTRead {
        let ticket: Int
        let task: Task<Void, Never>
        /// Something changed since it was sent: read once more after it.
        var isStale = false
    }

    nonisolated let events: AsyncStream<Event>
    private nonisolated let report: AsyncStream<Event>.Continuation
    private nonisolated let orders: AsyncStream<Order>
    private nonisolated let ordering: AsyncStream<Order>.Continuation

    private let backend: any PurserBackend
    private let socket: LiveSocket?
    private let clock: any Clock<Duration>

    private var registry = LiveRegistry()
    private var status = LiveStatus.off
    private var connection: Connection?
    /// The generation of the last token any socket was given.
    private var lastGeneration = 0
    private var isOpen = false
    private var isDisrupted = false
    /// The wait before connecting again.
    private var waiting: Task<Void, Never>?
    private var fallback = Fallback.none
    private var ticking: Task<Void, Never>?
    /// What the socket was asked and has not answered.
    private var asked: [String: Task<Void, Never>] = [:]
    private var reading: [String: RESTRead] = [:]
    private var tickets = 0
    private var noticed: Task<Void, Never>?

    /// `socket` nil: every read is polled.
    init(backend: any PurserBackend, socket: LiveSocket?, clock: any Clock<Duration>) {
        self.backend = backend
        self.socket = socket
        self.clock = clock
        (events, report) = AsyncStream.makeStream()
        (orders, ordering) = AsyncStream.makeStream()
    }

    /// Orders are carried out in the order they are given.
    nonisolated func order(_ order: Order) { ordering.yield(order) }

    /// Works until the sign-in is over or the task is cancelled. Call it once.
    func run() async {
        // Each part returns whether the sign-in is over.
        await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await order in self.orders { await self.carryOut(order) }
                return false
            }
            if let socket {
                fallBack(atOnce: false)
                group.addTask { await self.keepOpen(socket.link) }
                group.addTask {
                    for await credential in socket.link.credentials {
                        guard let credential else { return true }
                        await self.authenticate(with: credential)
                    }
                    return false
                }
                group.addTask {
                    for await _ in socket.disruptions() { await self.disrupted() }
                    return false
                }
            } else {
                fallBack(atOnce: true)
            }
            for await isOver in group where isOver { group.cancelAll() }
        }
        ticking?.cancel()
        noticed?.cancel()
        for read in reading.values { read.task.cancel() }
        reading = [:]
        show(.off)
        report.finish()
    }

    private func show(_ new: LiveStatus) {
        if new == status { return }
        status = new
        report.yield(.status(new))
    }

    /// Runs `work` on this actor after a delay, unless it is cancelled first.
    private func after(
        _ delay: Duration, _ work: @escaping (isolated LiveDriver) -> Void
    ) -> Task<Void, Never> {
        Task {
            guard (try? await pause(delay)) != nil else { return }
            work(self)
        }
    }

    /// Also throws when the task was cancelled just as the wait ended.
    private func pause(_ delay: Duration) async throws {
        try await clock.sleep(for: delay)
        try Task.checkCancellation()
    }

    // MARK: Orders

    private func carryOut(_ order: Order) {
        switch order {
        case .subscribe(let id, let request):
            registry.subscribe(id, request)
            begin(id)
        case .resume(let id):
            registry.resume(id)
            begin(id)
        case .pause(let id):
            if let frame = registry.pause(id) { send(frame) }
            forget(id)
        case .unsubscribe(let id):
            if let frame = registry.unsubscribe(id) { send(frame) }
            forget(id)
        case .refresh(let paths):
            let ids = registry.reads.filter { _, read in
                !read.isPaused && paths.contains(read.request.path)
            }.keys
            for id in ids { if isOpen { ask(id) } else { poll([id], again: true) } }
        }
    }

    private func begin(_ id: String) {
        guard let read = registry.reads[id] else { return }
        if isOpen {
            ask(id)
        } else if fallback == .all || (fallback == .empty && read.isEmpty) {
            poll([id])
        }
    }

    private func forget(_ id: String) {
        asked.removeValue(forKey: id)?.cancel()
        reading.removeValue(forKey: id)?.task.cancel()
    }

    /// Asks the open socket for a read, or REST when the socket does not take it.
    private func ask(_ id: String) {
        guard let frame = registry.ask(id) else {
            if registry.reads[id]?.isPaused == false { poll([id], again: true) }
            return
        }
        send(frame)
        asked[id]?.cancel()
        asked[id] = after(LiveProtocol.answerLimit) { driver in
            driver.asked[id] = nil
            driver.poll([id])
        }
    }

    // MARK: The socket

    /// Connects, and connects again after every loss. Returns whether the sign-in is over.
    private func keepOpen(_ link: any LiveLink) async -> Bool {
        var reconnect = Backoff.reconnect
        var evicted = Backoff.evicted
        show(.connecting)
        while !Task.isCancelled {
            isDisrupted = false
            let (end, wasOpen) = await session(link)
            if wasOpen { reconnect.reset() }
            var delay = Duration.zero
            switch end {
            case .signedOut:
                return true
            case .disrupted:
                show(.reconnecting)
                reconnect.reset()
            case .refused(let status):
                Log.live.notice("The live socket was refused with \(status).")
                show(.unavailable)
                fallBack(atOnce: true)
                delay = reconnect.next()
            case .closed(let code):
                Log.live.notice("The live socket closed (\(code ?? 0)).")
                switch AfterClose(code: code) {
                case .renewToken:
                    show(.reconnecting)
                    // Every token this socket had was refused. The grant knows whether there is a
                    // newer one already, and asks the server once if not.
                    do {
                        _ = try await link.unauthorized(generation: lastGeneration)
                    } catch PurserError.signedOut {
                        return true
                    } catch {}
                    delay = reconnect.next()
                case .waitLong:
                    show(.unavailable)
                    fallBack(atOnce: true)
                    delay = evicted.next()
                case .waitAtLeast30Seconds:
                    show(.reconnecting)
                    delay = max(reconnect.next(), LiveProtocol.rejectedDelay)
                case .reconnect:
                    show(.reconnecting)
                    delay = reconnect.next()
                }
            }
            if !isDisrupted, delay > .zero, !Task.isCancelled { await wait(delay) }
            if isDisrupted { reconnect.reset() }
        }
        return false
    }

    /// Waits unless the Mac wakes up or changes networks.
    private func wait(_ delay: Duration) async {
        let wait = after(delay) { _ in }
        waiting = wait
        await withTaskCancellationHandler {
            await wait.value
        } onCancel: {
            wait.cancel()
        }
        waiting = nil
    }

    private func disrupted() {
        isDisrupted = true
        waiting?.cancel()
        // Not `close`: on a network that is gone nobody would answer it.
        connection?.arrivals.finish()
    }

    /// One socket, from connecting to its end.
    private func session(_ link: any LiveLink) async -> (End, wasOpen: Bool) {
        let credential: Credential
        let channel: any LiveChannel
        do {
            credential = try await link.credential()
            channel = try link.open()
        } catch PurserError.signedOut {
            return (.signedOut, false)
        } catch {
            return (.closed(nil), false)
        }
        let (inbox, arrivals) = AsyncStream.makeStream(of: String.self)
        let (outbox, departures) = AsyncStream.makeStream(of: String.self)
        let receiving = Task.detached {
            while let text = try? await channel.receive() { arrivals.yield(text) }
            arrivals.finish()
        }
        // One at a time, so that frames leave in order. When sending fails, receiving does too.
        let sending = Task.detached {
            for await text in outbox { try? await channel.send(text) }
        }
        let limit = after(LiveProtocol.openingLimit) { _ in arrivals.finish() }
        connection = Connection(arrivals: arrivals, departures: departures)
        authenticate(with: credential)
        for await text in inbox {
            guard let frame = ServerFrame(text) else {
                Log.live.error("A frame on the live socket could not be read.")
                continue
            }
            if case .ready = frame { limit.cancel() }
            take(frame)
        }

        let wasOpen = isOpen
        let end: End
        if isDisrupted || Task.isCancelled {
            end = .disrupted
        } else if !wasOpen, let status = channel.status, status != 101 {
            end = .refused(status)
        } else {
            end = .closed(channel.closeCode)
        }
        limit.cancel()
        receiving.cancel()
        sending.cancel()
        connection?.spacing?.cancel()
        connection?.renewal?.cancel()
        connection = nil
        for wait in asked.values { wait.cancel() }
        asked = [:]
        if isOpen {
            isOpen = false
            if !Task.isCancelled { fallBack(atOnce: false) }
        }
        // Last: once it is closed, nothing of this connection waits any more.
        channel.close()
        return (end, wasOpen)
    }

    private func send(_ frame: String) {
        if isOpen { connection?.departures.yield(frame) }
    }

    private func take(_ frame: ServerFrame) {
        switch frame {
        case .ready(let maximumReads):
            connection?.awaitsReady = false
            if !isOpen { opened(maximumReads: maximumReads) }
        case .authRequired:
            renewToken()
        case .error(id: nil, let code):
            Log.live.notice("The live socket reported \(code, privacy: .public).")
            if code == "auth_too_soon" { authenticateAgain() }
        case .refetch(let ids):
            for id in ids where registry.reads[id] != nil { ask(id) }
        case .changed(let changed):
            report.yield(.changed(changed))
            readAgainOverREST()
        case .answer, .unchanged, .error:
            if let note = registry.apply(frame) { take(note) }
        case .unknown:
            break
        }
    }

    private func take(_ note: LiveRegistry.Note) {
        switch note {
        case .answer(let id, let reading):
            // An answer over REST that is still on its way may be older than this one.
            forget(id)
            report.yield(.answer(id: id, reading))
        case .unchanged(let id):
            forget(id)
            report.yield(.unchanged(id: id))
        case .movedToREST(let id):
            asked.removeValue(forKey: id)?.cancel()
            poll([id], again: true)
        }
    }

    private func opened(maximumReads: Int?) {
        isOpen = true
        show(.on)
        registry.reopened(maximumReads: maximumReads)
        fallback = .none
        ticking?.cancel()
        ticking = Task {
            while (try? await pause(LiveProtocol.pollInterval)) != nil {
                poll(registry.toPoll(socketIsOpen: true))
            }
        }
        for id in registry.reads.keys.sorted() { ask(id) }
    }

    // MARK: The token

    /// Gives the socket a token, unless it has this one or a newer one.
    private func authenticate(with credential: Credential) {
        guard let current = connection, credential.generation > current.generation else { return }
        if current.spacing != nil {
            connection?.next = credential
            return
        }
        current.departures.yield(ClientFrame.auth(token: credential.token).text)
        lastGeneration = credential.generation
        connection?.generation = credential.generation
        connection?.awaitsReady = true
        connection?.next = nil
        connection?.spacing = after(LiveProtocol.authSpacing) { driver in
            driver.connection?.spacing = nil
            if let next = driver.connection?.next { driver.authenticate(with: next) }
        }
    }

    /// The server wants a newer token than the one it has.
    private func renewToken() {
        // Sent before the server read the token that is on its way to it. Asking the grant now
        // would replace that one as well, and the server would ask again, without end.
        guard let current = connection, !current.awaitsReady, current.next == nil,
            current.renewal == nil, let link = socket?.link
        else { return }
        let generation = current.generation
        connection?.renewal = Task {
            let credential = try? await link.unauthorized(generation: generation)
            if Task.isCancelled { return }
            connection?.renewal = nil
            // Without one, the server closes the socket soon, and `keepOpen` goes on from there.
            if let credential { authenticate(with: credential) }
        }
    }

    /// The server ignored the last token because it came too soon.
    private func authenticateAgain() {
        guard let current = connection, let link = socket?.link else { return }
        let refused = current.generation
        current.spacing?.cancel()
        connection?.spacing = after(LiveProtocol.authSpacing) { driver in
            driver.connection?.spacing = nil
            driver.connection?.renewal = Task {
                let credential = try? await link.credential()
                if Task.isCancelled { return }
                driver.connection?.renewal = nil
                if driver.connection?.generation == refused { driver.connection?.generation = 0 }
                if let credential { driver.authenticate(with: credential) }
            }
        }
    }

    // MARK: REST

    /// Starts to read over REST in place of the socket: after 2 seconds what has nothing to show,
    /// after 30 seconds everything, and then every 30 seconds. `atOnce` when it is known that the
    /// server answers and the socket will not open.
    private func fallBack(atOnce: Bool) {
        if atOnce, fallback == .all { return }
        fallback = .none
        ticking?.cancel()
        ticking = Task {
            do {
                if !atOnce {
                    try await pause(LiveProtocol.emptyLimit)
                    fallback = .empty
                    poll(registry.empty)
                    try await pause(LiveProtocol.pollInterval - LiveProtocol.emptyLimit)
                }
                fallback = .all
                while true {
                    poll(registry.toPoll(socketIsOpen: false))
                    try await pause(LiveProtocol.pollInterval)
                }
            } catch {}
        }
    }

    /// A write may have changed what the socket does not carry.
    private func readAgainOverREST() {
        guard noticed == nil, !registry.toPoll(socketIsOpen: true).isEmpty else { return }
        noticed = after(LiveProtocol.noticeDelay) { driver in
            driver.noticed = nil
            driver.poll(driver.registry.toPoll(socketIsOpen: driver.isOpen), again: true)
        }
    }

    /// Reads these over REST, one request at a time for each. `again`: an answer that is already on
    /// its way may be too old.
    private func poll(_ ids: [String], again: Bool = false) {
        for id in ids {
            guard let request = registry.reads[id]?.request else { continue }
            if reading[id] != nil {
                if again { reading[id]?.isStale = true }
                continue
            }
            tickets += 1
            let ticket = tickets
            let task = Task { [backend] in
                let answer: Result<APIAnswer, any Error>
                do {
                    answer = .success(try await backend.send(request))
                } catch {
                    answer = .failure(error)
                }
                finished(id, ticket, answer)
            }
            reading[id] = RESTRead(ticket: ticket, task: task)
        }
    }

    private func finished(_ id: String, _ ticket: Int, _ answer: Result<APIAnswer, any Error>) {
        guard let read = reading[id], read.ticket == ticket else { return }
        reading[id] = nil
        switch answer {
        case .success(let answer):
            switch registry.polled(id, answer) {
            case .answer(let id, let reading): report.yield(.answer(id: id, reading))
            case .unchanged(let id): report.yield(.unchanged(id: id))
            case .movedToREST, nil: break
            }
        case .failure(let error):
            if let error = PurserError(thrown: error) { report.yield(.failed(id: id, error)) }
        }
        if read.isStale { poll([id]) }
    }
}
