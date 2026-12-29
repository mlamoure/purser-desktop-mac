import Observation
import PurserKit

/// Reads one chart after another and keeps the last while the next is on its way.
@MainActor @Observable final class ChartLoader {
    /// The last chart that came, and what it answers.
    private(set) var model: (any ChartModel)?
    private(set) var shown: ChartRequest?
    /// What did not load, in the web's words.
    private(set) var problem: String?
    private(set) var request: ChartRequest?

    /// The chart on screen answers an earlier choice, so it is dimmed.
    var isStale: Bool { model != nil && shown != request }
    var isLoading: Bool { model == nil && problem == nil }

    @ObservationIgnored private var reads: Reads?
    @ObservationIgnored private var values: Values?
    @ObservationIgnored private var watch: Watch?
    /// The history alone, read while the forecast fails.
    @ObservationIgnored private var history: Watch?
    @ObservationIgnored private var again: Task<Void, Never>?

    /// How long to wait after a 503 that does not say: the web's two seconds.
    static let pause = 2

    isolated deinit { again?.cancel() }

    func load(_ request: ChartRequest, reads: Reads, values: Values) {
        self.request = request
        self.reads = reads
        self.values = values
        again?.cancel()
        again = nil
        history = nil
        problem = nil
        watch = reads.watchChart(request, values: values) { [weak self] in
            self?.take($0, for: request)
        }
        if isPaused { watch?.pause() }
    }

    /// Reads nothing while nobody can see the chart.
    var isPaused = false {
        didSet {
            guard isPaused != oldValue else { return }
            for watch in [watch, history] { isPaused ? watch?.pause() : watch?.resume() }
        }
    }

    /// Asks again now, after a failure.
    func tryAgain() {
        guard let request else { return }
        reads?.refresh(request.request.path)
    }

    private func take(_ result: Result<any ChartModel, PurserError>, for request: ChartRequest) {
        guard request == self.request else { return }
        again?.cancel()
        again = nil
        switch result {
        case .success(let model):
            history = nil
            problem = nil
            show(model, for: request)
        case .failure(.refused(503, _, _, let retryAfter, _)):
            // The server is busy with new bank activity. What is on screen stays.
            askAgain(request, after: max(retryAfter ?? Self.pause, 1))
        case .failure(let error):
            fail(error, request)
        }
    }

    private func show(_ model: any ChartModel, for request: ChartRequest) {
        self.model = model
        shown = request
    }

    /// A refusal that is repeated word for word arrives only once, so this goes on until another
    /// answer comes.
    private func askAgain(_ request: ChartRequest, after seconds: Int) {
        again = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(seconds))
                if Task.isCancelled { return }
                if self?.isPaused == false { self?.reads?.refresh(request.request.path) }
            }
        }
    }

    private func fail(_ error: PurserError, _ request: ChartRequest) {
        let sentence = ErrorWords(error).sentence
        guard request.forecast != nil, request.history != nil, let reads, let values else {
            problem = request.failure(sentence, forecast: false)
            return
        }
        problem = request.failure(sentence, forecast: true)
        var alone = request
        alone.forecast = nil
        history = reads.watchChart(alone, values: values) { [weak self] result in
            guard let self, self.request == request else { return }
            switch result {
            case .success(let model): show(model, for: request)
            case .failure(let error):
                problem = request.failure(ErrorWords(error).sentence, forecast: false)
            }
        }
    }
}
