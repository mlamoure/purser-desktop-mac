/// The rows of one register under one set of filters in one order, read a page at a time as they
/// come into view. Another filter or order is another list: answers of the old one never arrive.
///
/// In the usual order a page that follows one already read is asked for by the server's cursor, any
/// other by its offset. The pages read last stay watched, so a change arrives by itself. A change
/// to a page read earlier is read again when a notice names one of its rows.
@MainActor public final class RegisterList {
    public struct Page: Sendable {
        public let rows: [RegisterTransaction]
        public let offset: Int
        public let total: Int
        public let didYouMean: String?
        /// The rows this answer replaces. Nil the first time.
        public let previous: [RegisterTransaction]?
    }

    public var onPage: ((Page) -> Void)?
    /// A range that could not be read, and why.
    public var onFailure: ((Range<Int>, PurserError) -> Void)?

    public let query: [(String, String)]
    public let order: RegisterOrder
    public private(set) var total: Int?

    private struct Held {
        let range: Range<Int>
        var watch: Watch?
        var rows: [RegisterTransaction]?
        /// `rows` are of an earlier read.
        var isBehind = false
    }

    private let reads: Reads
    private var pages: [Held] = []
    /// Where the page at an offset begins, as the page before it said.
    private var cursors: [Int: String] = [:]
    private var isPaused = false

    /// The first read is short, so that the first screen of rows is there at once.
    public static let head = 50
    /// The pages that stay watched, the first one always among them.
    static let watched = 5

    public init(reads: Reads, query: [(String, String)], order: RegisterOrder) {
        self.reads = reads
        self.query = query
        self.order = order
    }

    public func start() { read(0..<Self.head) }

    /// Reads the rows in `range`, at most a page of 200.
    public func read(_ range: Range<Int>) {
        // What the answer replaces, for the rows that glow.
        let rows = pages.first { $0.range == range }?.rows
        pages.removeAll {
            range.contains($0.range.lowerBound) && $0.range.upperBound <= range.upperBound
        }
        pages.append(Held(range: range, rows: rows, isBehind: rows != nil))
        let watch = reads.watch(request(range), as: RegisterPage.self) { [weak self] result in
            self?.take(result, range)
        }
        if isPaused { watch.pause() }
        if let index = pages.firstIndex(where: { $0.range == range }) { pages[index].watch = watch }
        // The oldest stop being watched; their rows stay.
        let others = pages.indices.filter { pages[$0].watch != nil && !pages[$0].range.contains(0) }
        for index in others.dropLast(Self.watched - 1)
        where pages[index].rows != nil && !pages[index].isBehind {
            pages[index].watch = nil
        }
    }

    /// While the page is out of sight.
    public func pause() {
        isPaused = true
        for page in pages { page.watch?.pause() }
    }

    public func resume() {
        isPaused = false
        for page in pages { page.watch?.resume() }
    }

    /// The server changed rows. A watched page brings its own answer; the others are read again.
    public func note(_ notice: ChangeNotice) {
        let names = Set(notice.rows.map { $0.id.lowercased() })
        let old = pages.filter { page in
            page.watch == nil
                && (notice.isBulk
                    || page.rows?.contains { names.contains($0.id.lowercased()) } ?? false)
        }
        for page in old { read(page.range) }
    }

    /// The rows read so far, with where each is.
    public func row(_ id: String) -> RegisterTransaction? {
        pages.lazy.compactMap { $0.rows?.first { $0.id == id } }.first
    }

    /// Every page that was read, for a table that has to show them again.
    public var pagesRead: [(offset: Int, rows: [RegisterTransaction])] {
        pages.compactMap { page in page.rows.map { (offset: page.range.lowerBound, rows: $0) } }
            .sorted { $0.offset < $1.offset }
    }

    private func request(_ range: Range<Int>) -> APIRequest {
        var items = query + order.query + [("limit", String(range.count))]
        if order.isUsual, total != nil, let cursor = cursors[range.lowerBound] {
            items += [("after", cursor), ("include_total", "false")]
        } else {
            items.append(("offset", String(range.lowerBound)))
        }
        return .get("/transactions", query: items)
    }

    private func take(_ result: Result<RegisterPage, PurserError>, _ range: Range<Int>) {
        guard let index = pages.firstIndex(where: { $0.range == range }) else { return }
        switch result {
        case .failure(let error):
            // Rows that are shown stay; the live status says that they may be old.
            if pages[index].rows == nil { pages.remove(at: index) }
            onFailure?(range, error)
        case .success(let page):
            let previous = pages[index].rows
            pages[index].rows = page.items
            pages[index].isBehind = false
            let count = page.total ?? total ?? range.lowerBound + page.items.count
            // The first answer tells the length; only another one later means that rows moved.
            let moved =
                total.map { $0 != count } ?? false
                || previous.map { $0.map(\.id) != page.items.map(\.id) } ?? false
            total = count
            // Where rows moved, the pages after them begin somewhere else. The table asks for the
            // ones it shows again.
            if moved {
                cursors = cursors.filter { $0.key <= range.lowerBound }
                pages.removeAll { $0.range.lowerBound > range.lowerBound }
            }
            cursors[range.lowerBound + page.items.count] = page.nextCursor
            onPage?(
                Page(
                    rows: page.items, offset: range.lowerBound, total: count,
                    didYouMean: page.didYouMean, previous: previous))
        }
    }
}
