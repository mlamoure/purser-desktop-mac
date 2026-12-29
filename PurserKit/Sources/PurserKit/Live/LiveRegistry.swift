/// The reads the app holds, whether or not a socket is open: what each asks for, the tag of the
/// copy the app has, and whether the socket refused it. No I/O: the driver sends what this returns.
struct LiveRegistry {
    enum Via: Equatable {
        case socket
        /// The socket refused it with this code, or it does not fit.
        case rest(String)
    }

    struct Read {
        let request: APIRequest
        var via = Via.socket
        /// The tag of the copy the app has, when that copy came from the socket.
        var etag: String?
        /// The copy the app has, when that came over REST.
        var polled: APIAnswer?
        /// The page that shows it is out of sight.
        var isPaused = false
        /// The socket's last answer refused the token.
        var wasUnauthorized = false

        var isEmpty: Bool { etag == nil && polled == nil }
    }

    /// What a frame, or an answer over REST, means for the pages.
    enum Note: Equatable {
        case answer(id: String, Reading)
        /// The copy the app has is current.
        case unchanged(id: String)
        /// The socket refused this read, so it is read over REST from now on.
        case movedToREST(id: String)
    }

    private(set) var reads: [String: Read] = [:]
    var maximumReads = LiveProtocol.maximumReads

    /// Adds a read. `ask` for it next.
    mutating func subscribe(_ id: String, _ request: APIRequest) {
        var read = Read(request: request)
        // Only a GET can be subscribed to.
        if request.method != "GET" || request.body != nil {
            read.via = .rest("not_live")
        } else if reads.values.count(where: { $0.via == .socket && !$0.isPaused }) >= maximumReads {
            read.via = .rest("too_many")
        }
        reads[id] = read
    }

    /// The frame that asks for a read, with the tag of the copy the app has. Nil when the socket is
    /// not to be asked: the read is paused, or REST has it.
    mutating func ask(_ id: String) -> String? {
        guard let read = reads[id], read.via == .socket, !read.isPaused else { return nil }
        let text = ClientFrame.subscribe(id: id, read.request, etag: read.etag).text
        guard text.utf8.count <= LiveProtocol.maximumFrame else {
            reads[id]?.via = .rest("too_large")
            return nil
        }
        return text
    }

    /// Stops a read but keeps its tag, so that `resume` asks only for what changed. Returns the
    /// frame for an open socket.
    mutating func pause(_ id: String) -> String? {
        guard let read = reads[id], !read.isPaused else { return nil }
        reads[id]?.isPaused = true
        return ClientFrame.unsubscribe(id: id).text
    }

    /// The read is wanted again. `ask` for it, or read it over REST.
    mutating func resume(_ id: String) { reads[id]?.isPaused = false }

    /// Returns the frame for an open socket.
    mutating func unsubscribe(_ id: String) -> String? {
        guard let read = reads.removeValue(forKey: id), !read.isPaused else { return nil }
        return ClientFrame.unsubscribe(id: id).text
    }

    /// The socket is open: what the server briefly could not read goes back to it.
    mutating func reopened(maximumReads: Int?) {
        self.maximumReads = maximumReads ?? LiveProtocol.maximumReads
        for (id, read) in reads where read.via == .rest("unavailable") { reads[id]?.via = .socket }
    }

    /// The reads that need REST: all of them while the socket is closed, else those it refused.
    func toPoll(socketIsOpen: Bool) -> [String] {
        reads.filter { !$0.value.isPaused && (!socketIsOpen || $0.value.via != .socket) }
            .keys.sorted()
    }

    /// The reads whose pages have nothing to show yet.
    var empty: [String] { reads.filter { !$0.value.isPaused && $0.value.isEmpty }.keys.sorted() }

    /// Takes an answer over REST. Nil when nobody wants it any more.
    mutating func polled(_ id: String, _ answer: APIAnswer) -> Note? {
        guard let read = reads[id] else { return nil }
        if let last = read.polled, last.status == answer.status, last.body == answer.body {
            return .unchanged(id: id)
        }
        reads[id]?.polled = answer
        // The socket's copy is no longer the one shown. With its tag, the server could say
        // "unchanged" about a copy the page has already replaced.
        reads[id]?.etag = nil
        return .answer(id: id, Reading(answer))
    }

    /// Takes a frame about one read. Frames about the whole socket are the driver's.
    mutating func apply(_ frame: ServerFrame) -> Note? {
        switch frame {
        case .answer(let id, let etag, let reading):
            guard let read = reads[id] else { return nil }
            if reading.status == 401 {
                // About the socket's token, not the read. The server asks for another token and then
                // answers again. A second time in a row, REST has the last word.
                reads[id]?.wasUnauthorized = true
                return read.wasUnauthorized ? moveToREST(id, "unauthorized") : nil
            }
            reads[id]?.wasUnauthorized = false
            reads[id]?.etag = etag
            reads[id]?.polled = nil
            // The server kept a read it once refused, and now it can be sent.
            reads[id]?.via = .socket
            return .answer(id: id, reading)
        case .unchanged(let id, let etag):
            guard reads[id] != nil else { return nil }
            reads[id]?.wasUnauthorized = false
            reads[id]?.etag = etag
            return .unchanged(id: id)
        case .error(let id?, let code):
            return moveToREST(id, code)
        default:
            return nil
        }
    }

    private mutating func moveToREST(_ id: String, _ code: String) -> Note? {
        guard reads[id] != nil else { return nil }
        reads[id]?.via = .rest(code)
        return .movedToREST(id: id)
    }
}
