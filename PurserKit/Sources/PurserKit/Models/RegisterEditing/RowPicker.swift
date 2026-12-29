import Foundation
import Observation

/// A sheet that asks for one of several transactions: the bank row that paid a planned one, a
/// transfer's other side.
@MainActor @Observable public final class RowPicker {
    public struct Row: Hashable, Sendable, Identifiable {
        public let id: String
        public let date: String
        public let name: String
        public let amount: String
        /// The account, or how far the day is.
        public let note: String
        public let spoken: String
        let pair: TransferPair?
    }

    public let title: String
    public let question: String?
    public let action: String
    /// What the sheet says while it reads, and when there is nothing to choose from.
    public let reading: String
    public let none: String
    /// The answer that chooses no row. `None, Record a Transfer to Savings`
    public let noneAction: String?
    /// Whether the chosen pair can be refused for good.
    public let canReject: Bool

    public private(set) var rows: [Row] = []
    public private(set) var isReading = true
    public private(set) var problem: String?
    public var selection: String? { didSet { if selection != oldValue { chosen() } } }
    /// The rule that could link the next ones, for a choice that links two rows.
    public private(set) var link: LinkModel?

    @ObservationIgnored private let load: () async throws -> (rows: [Row], best: String?)
    @ObservationIgnored private let links: ((Row) -> LinkModel)?

    init(
        title: String, question: String? = nil, action: String,
        reading: String = "Loading bank transactions…", none: String, noneAction: String? = nil,
        canReject: Bool = false, links: ((Row) -> LinkModel)? = nil,
        load: @escaping () async throws -> (rows: [Row], best: String?)
    ) {
        self.title = title
        self.question = question
        self.action = action
        self.reading = reading
        self.none = none
        self.noneAction = noneAction
        self.canReject = canReject
        self.links = links
        self.load = load
    }

    public func read() async {
        isReading = true
        problem = nil
        do {
            let found = try await load()
            rows = found.rows
            if !rows.contains(where: { $0.id == selection }) { selection = found.best }
        } catch {
            if error is CancellationError || Task.isCancelled { return }
            problem = ErrorWords(error).sentence
        }
        isReading = false
    }

    var chosenRow: Row? { rows.first { $0.id == selection } }

    private func chosen() {
        link = chosenRow.flatMap { row in links?(row) }
        if let link { Task { await link.read() } }
    }

    /// What goes with the link that is made.
    public var options: LinkOptions { link?.options ?? LinkOptions() }
}
