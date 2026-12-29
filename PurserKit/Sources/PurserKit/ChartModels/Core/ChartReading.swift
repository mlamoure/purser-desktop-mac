/// Which day or bar of a chart is being read, by the pointer or from the keyboard, and whether its
/// card stays open.
public struct ChartReading: Sendable {
    public enum Move: Hashable, Sendable {
        case by(Int)
        case nextScheduled, previousScheduled
        case first, last
    }

    public private(set) var steps: [ChartStep]
    private var firstStep: Int
    /// Nil: nothing is read, and no card shows.
    public private(set) var index: Int?
    public private(set) var isPinned = false

    public init(_ model: any ChartModel) {
        steps = model.steps
        firstStep = model.firstStep
    }

    public var step: ChartStep? { index.map { steps[$0] } }

    /// What VoiceOver reads before anything is chosen.
    public var stepOrFirst: ChartStep? {
        step ?? (steps.indices.contains(firstStep) ? steps[firstStep] : nil)
    }

    public var scheduled: [Int] { steps.indices.filter { steps[$0].isScheduled } }

    /// Another answer came: the same day stays read, if it is still there.
    public mutating func show(_ model: any ChartModel) {
        let place = step?.place
        steps = model.steps
        firstStep = model.firstStep
        index = place.flatMap { place in steps.firstIndex { $0.place == place } }
        isPinned = isPinned && step?.pins == true
    }

    /// Moves to another step, at most to the ends. The first move starts at the chart's own first
    /// step: today.
    public mutating func move(_ move: Move) {
        guard !steps.isEmpty else { return }
        let from = index ?? min(max(firstStep, 0), steps.count - 1)
        let scheduled = scheduled
        let next: Int? =
            switch move {
            case .nextScheduled where scheduled.isEmpty, .previousScheduled where scheduled.isEmpty:
                nil
            case .by(let count): min(max(from + count, 0), steps.count - 1)
            case .nextScheduled:
                ChartGeometry.scheduledStep(from: from, forward: true, among: scheduled)
            case .previousScheduled:
                ChartGeometry.scheduledStep(from: from, forward: false, among: scheduled)
            case .first: 0
            case .last: steps.count - 1
            }
        guard let next else { return }
        if next != index { isPinned = false }
        index = next
    }

    /// The pointer is at `x`, or gone. `xs` holds each step's place. A pinned card stays.
    public mutating func point(at x: Double?, _ xs: [Double]) {
        guard !isPinned else { return }
        index = x.flatMap { ChartGeometry.snap(xs, to: $0, scheduled: scheduled) }
    }

    public mutating func point(atStep index: Int?) {
        guard !isPinned else { return }
        self.index = index.flatMap { steps.indices.contains($0) ? $0 : nil }
    }

    /// Opens the step that is read, and keeps its card if it has more to say than its value.
    public mutating func open() -> ChartTarget? {
        guard let step = step ?? stepOrFirst else { return nil }
        if index == nil { index = steps.firstIndex(of: step) }
        isPinned = step.pins
        return step.opens
    }

    /// False: there was nothing to close, so the key is somebody else's.
    public mutating func close() -> Bool {
        guard index != nil else { return false }
        index = nil
        isPinned = false
        return true
    }
}
