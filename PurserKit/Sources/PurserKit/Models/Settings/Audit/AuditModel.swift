import Foundation
import Observation

/// The audit log: the entries read so far, newest first, and what else there is to know about it.
///
/// It does not follow the server by itself: a log that grows while it is read would move under the
/// reader. It is read again when it is opened and when the filter changes.
@MainActor @Observable public final class AuditModel {
    public private(set) var entries: [AuditEntry] = []
    /// Whether the first page has come.
    public private(set) var isRead = false
    public private(set) var isReading = false
    public private(set) var problem: ErrorWords?
    public private(set) var options: AuditOptions?
    /// Why there is nothing to choose from in the filter.
    public private(set) var optionsProblem: ErrorWords?
    public private(set) var isExporting = false
    /// Account names by ledger path, which is how most entries name an account, and by id.
    public private(set) var accountNames: [String: String] = [:]
    public var filter = AuditFilter() {
        didSet { if filter != oldValue { reload() } }
    }

    @ObservationIgnored private unowned let session: AppSession
    @ObservationIgnored private var watches: [Watch] = []
    @ObservationIgnored private var reading: Task<Void, Never>?
    /// The end of the period, the same for every page and for an export.
    @ObservationIgnored private var asOf = Date.now
    private var next: String?

    public init(session: AppSession) { self.session = session }

    public var hasMore: Bool { next != nil }

    /// What the status line says after the number of entries.
    public func status(_ values: Values) -> String {
        [
            entries.isEmpty ? nil : hasMore ? "more available" : "all matching entries loaded",
            options?.retention(values),
        ].compactMap(\.self).joined(separator: " · ")
    }

    // MARK: Reading

    public func start() {
        guard watches.isEmpty, let reads = session.reads else { return }
        struct Account: Decodable, Sendable {
            let id: String
            let path: String
            let name: String
        }
        watches = [
            reads.watch(.get("/audit/options"), as: AuditOptions.self) { [weak self] in
                switch $0 {
                case .success(let options):
                    self?.options = options
                    self?.optionsProblem = nil
                case .failure(let error): self?.optionsProblem = ErrorWords(error)
                }
            },
            reads.watch(
                .get(
                    "/accounts", query: [("include_hidden", "true"), ("include_closed", "true")]),
                as: [Account].self
            ) { [weak self] in
                guard let accounts = try? $0.get() else { return }
                self?.accountNames = Dictionary(
                    accounts.flatMap { [($0.path, $0.name), ($0.id, $0.name)] }
                ) { $1 }
            },
        ]
        reload()
    }

    public func stop() {
        watches = []
        reading?.cancel()
        reading = nil
        isReading = false
    }

    /// Reads from the newest entry again. What was read stays until the answer comes.
    public func reload() {
        guard !watches.isEmpty else { return }
        asOf = .now
        read(after: nil)
    }

    /// Reads the next, older page, once at a time. After a failure only `reload` reads again.
    public func readMore() {
        if let next, !isReading, problem == nil { read(after: next) }
    }

    /// Asks again for what could not be read.
    public func retry() {
        if entries.isEmpty { return reload() }
        problem = nil
        readMore()
    }

    private func read(after cursor: String?) {
        guard let client = session.client else { return }
        reading?.cancel()
        isReading = true
        let request = filter.page(asOf: asOf, after: cursor)
        reading = Task { [weak self] in
            do {
                let page = try await client.get(request, as: AuditPage.self)
                guard let self, !Task.isCancelled else { return }
                if cursor == nil {
                    entries = page.items
                } else {
                    let known = Set(entries.map(\.id))
                    entries += page.items.filter { !known.contains($0.id) }
                }
                next = page.next
                problem = nil
                isRead = true
                isReading = false
            } catch {
                guard let self, !Task.isCancelled, !(error is CancellationError) else { return }
                // Entries of another filter must not stand under this one.
                if cursor == nil {
                    entries = []
                    next = nil
                }
                problem = ErrorWords(error)
                isReading = false
            }
        }
    }

    // MARK: Export

    /// The server's own file, unchanged, of everything the filter finds.
    public func export(as format: AuditExportFormat) async throws -> Data {
        guard let client = session.client, let reads = session.reads else {
            throw PurserError.signedOut("")
        }
        isExporting = true
        defer { isExporting = false }
        let file = try await client.write(filter.export(asOf: asOf, as: format)).body
        // Signed out meanwhile: it is not for whoever is at this Mac now.
        guard reads === session.reads else { throw CancellationError() }
        return file
    }

    /// Writes an exported file where the person chose, readable only by them: it names merchants,
    /// people and amounts.
    public nonisolated static func write(_ data: Data, to file: URL) throws {
        let path = file.path(percentEncoded: false)
        let isPrivate: [FileAttributeKey: Any] = [.posixPermissions: 0o600]
        // Closed to others before anything is in it. A volume without permissions still takes it.
        _ = FileManager.default.createFile(atPath: path, contents: nil, attributes: isPrivate)
        try? FileManager.default.setAttributes(isPrivate, ofItemAtPath: path)
        try data.write(to: file)
    }
}
