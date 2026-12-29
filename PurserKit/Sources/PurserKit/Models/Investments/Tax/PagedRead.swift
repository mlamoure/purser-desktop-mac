import Observation

/// A list the server gives a page at a time, read to its end. What was read before stands until the
/// first page of the next list is there.
@MainActor @Observable final class PagedRead<Subject: Equatable & Sendable, Value>
where Value: Decodable & Sendable {
    private var pages: [SpendingPart<Subject, Value>] = [SpendingPart()]
    /// Where each page was asked to begin.
    private var asked: [String?] = [nil]
    private var before: (subject: Subject, pages: [Value])?

    @ObservationIgnored private let next: (Value) -> String?
    @ObservationIgnored private var subject: Subject?
    @ObservationIgnored var isPaused = false {
        didSet { for page in pages { page.isPaused = isPaused } }
    }

    /// `next` is where a page says the one after it begins.
    init(next: @escaping (Value) -> String?) { self.next = next }

    /// Asks for the first page, and for each that is known to follow. Called again when `cursors`
    /// changes.
    func read(
        about subject: Subject, from reads: Reads, _ request: (_ cursor: String?) -> APIRequest
    ) {
        if self.subject != subject, let answer { before = answer }
        self.subject = subject
        var index = 0
        var cursor: String?
        var starts: [String?] = []
        while true {
            if pages.count == index { pages.append(SpendingPart()) }
            let page = pages[index]
            page.isPaused = isPaused
            page.read(request(cursor), about: subject, from: reads)
            starts.append(cursor)
            index += 1
            guard let answer = current(page), let more = next(answer) else { break }
            cursor = more
        }
        if pages.count > index { pages.removeSubrange(index...) }
        if asked != starts { asked = starts }
    }

    private func current(_ page: SpendingPart<Subject, Value>) -> Value? {
        guard !page.isStale, let answer = page.answer, answer.subject == subject else { return nil }
        return answer.value
    }

    /// The pages that are here, from the first on, and what they are about.
    var answer: (subject: Subject, pages: [Value])? {
        // Observed, though what is asked for is not.
        let first = pages[0].answer
        guard let first, current(pages[0]) != nil else { return before }
        return (first.subject, Array(pages.map(current).prefix { $0 != nil }.compactMap(\.self)))
    }

    var cursors: [String?] { pages.map { $0.answer.flatMap { next($0.value) } } }
    /// Every page is here, each asked for where the one before it ends, and none follows the last.
    var isComplete: Bool {
        guard !isStale, asked.count == pages.count else { return false }
        var start: String?
        for (page, asked) in zip(pages, asked) {
            guard asked == start || page === pages.first, let answer = current(page) else {
                return false
            }
            start = next(answer)
        }
        return start == nil
    }
    var isStale: Bool { pages[0].isStale || (pages[0].answer == nil && before != nil) }
    var problem: PurserError? { pages.lazy.compactMap(\.problem).first }
}
