import Observation

/// One read of a page that asks for something else as the person chooses. What was read before
/// stands until the new answer is there.
@MainActor @Observable final class SpendingPart<Subject: Equatable & Sendable, Value>
where Value: Decodable & Sendable {
    /// The last answer, with what it is about.
    private(set) var answer: (subject: Subject, value: Value)?
    /// Why the last read failed.
    private(set) var problem: PurserError?
    private var asked: APIRequest?
    /// The question that `answer` answers.
    private(set) var answered: APIRequest?

    @ObservationIgnored private var watch: Watch?
    @ObservationIgnored private var subject: Subject?
    /// While nobody can see the page.
    @ObservationIgnored var isPaused = false {
        didSet {
            if isPaused == oldValue { return }
            isPaused ? watch?.pause() : watch?.resume()
        }
    }

    /// What is shown is an answer to an earlier question.
    var isStale: Bool { answer != nil && answered != asked }

    /// Asks. The same question again changes only what its answer is about.
    func read(_ request: APIRequest, about subject: Subject, from reads: Reads) {
        self.subject = subject
        guard request != asked else {
            if let answer, answered == request, answer.subject != subject {
                self.answer = (subject, answer.value)
            }
            return
        }
        asked = request
        problem = nil
        let new = reads.watch(request, as: Value.self) { [weak self] in
            self?.take($0, of: request)
        }
        if isPaused { new.pause() }
        watch = new
    }

    private func take(_ result: Result<Value, PurserError>, of request: APIRequest) {
        guard request == asked, let subject else { return }
        switch result {
        case .success(let value):
            answer = (subject, value)
            answered = request
            problem = nil
        case .failure(let error): problem = error
        }
    }
}
