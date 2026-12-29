import Foundation
import Observation

/// The Reconcile sheet: which not cleared transactions the bank's figure includes, until the two
/// sides are the same.
///
/// Nothing is added up here. Each change asks the server what the call would do, and Done makes
/// that same call. While an answer is on its way the last figures stay and nothing can be saved.
@MainActor @Observable public final class ReconcileModel {
    public let account: AccountSettings
    public private(set) var list: Reconcile.List?
    /// Why the list for the chosen day is not there. It stays until a list is.
    private var listProblem: String?
    /// Why there are no figures.
    private var figuresProblem: String?
    public var problem: String? { listProblem ?? figuresProblem }
    public private(set) var isSaving = false

    private var chosen: Reconcile.Target?
    private var chosenDay: LedgerDay?
    /// What the person ticked or cleared. The rest stands as it starts.
    private var answers: [String: Bool] = [:]
    private var shown: (question: Reconcile.Question, figures: Reconcile.Figures)?
    private var isReading = true
    private var isAsking = false

    @ObservationIgnored private let writer: AccountWriter
    @ObservationIgnored private let today: LedgerDay
    @ObservationIgnored private let pause: Duration?
    @ObservationIgnored private var watch: Watch?
    @ObservationIgnored private var waiting: Task<Void, Never>?
    /// Something changed while the server was answering: it is asked once more then.
    @ObservationIgnored private var asksAgain = false
    /// The list was read again because the server refused an item; the next such refusal is said.
    @ObservationIgnored private var hasReread = false

    /// `pause` is how long ticking rests before the server is asked; by the list's length when nil.
    public init(
        _ account: AccountSettings, writer: AccountWriter, today: LedgerDay, pause: Duration? = nil
    ) {
        self.account = account
        self.writer = writer
        self.today = today
        self.pause = pause
    }

    public func start() { if watch == nil { read() } }

    // MARK: What it is reconciled to

    public var online: Reconcile.OnlineBalance? { list?.online }

    public var target: Reconcile.Target {
        get { online == nil ? .statement : chosen ?? .online }
        set {
            guard newValue != target else { return }
            // A statement starts at the day the list has.
            if newValue == .statement, chosenDay == nil { chosenDay = list?.asOf }
            let day = readDay
            chosen = newValue
            changed(rereads: day != readDay)
        }
    }

    public var endingDate: LedgerDay {
        get { chosenDay ?? list?.asOf ?? today }
        set {
            guard newValue != endingDate else { return }
            chosenDay = newValue
            chosen = .statement
            changed(rereads: true)
        }
    }

    public var endingBalance: Money? {
        didSet {
            guard endingBalance != oldValue else { return }
            changed(rereads: false)
        }
    }

    /// The day the list is asked for. The server's own for an online balance.
    private var readDay: LedgerDay? { target == .statement ? chosenDay : nil }

    // MARK: Ticks

    /// Without a bank feed the first reconcile is of everything entered so far, so all of it
    /// starts ticked, and the person clears what the statement lacks.
    private var isFirst: Bool { !account.hasFeed && account.lastReconciled == nil }

    public func isTicked(_ item: Reconcile.Item) -> Bool {
        answers[item.id]
            ?? (isFirst
                || target == .online && online?.includesPending == true && item.isPendingAtBank)
    }

    public func tick(_ ids: some Sequence<String>, _ isTicked: Bool) {
        for id in ids { answers[id] = isTicked }
        changed(rereads: false)
    }

    /// Every item is ticked, none is, or some are, which is nil.
    public var allTicked: Bool? {
        let items = list?.items ?? []
        let count = items.count(where: isTicked)
        return count == 0 ? false : count == items.count ? true : nil
    }

    // MARK: Figures

    /// What is on screen now, as a question. None while the list is of another day than the
    /// statement: its items would leave out what came since.
    private var question: Reconcile.Question? {
        guard let list, listProblem == nil, target == .online || list.asOf == endingDate
        else { return nil }
        let ids = list.items.filter(isTicked).map(\.id)
        if target == .online, let online = list.online {
            return .init(
                target: .online, asOf: online.date, balance: online.statementBalance, ids: ids)
        }
        return .init(target: .statement, asOf: endingDate, balance: endingBalance, ids: ids)
    }

    /// Purser's side. None without the list that it adds up.
    public var figures: Reconcile.Figures? { listProblem == nil ? shown?.figures : nil }

    /// The same figures where they are compared with the balance that is chosen now. One figure
    /// must not stand under the other's name.
    public var compared: Reconcile.Figures? {
        guard let shown, shown.question.balance != nil, shown.question.target == target,
            target == .online || endingBalance != nil
        else { return nil }
        return figures
    }

    /// The figures answer exactly what is ticked and typed, and nothing is being read.
    public var isCurrent: Bool {
        compared != nil && shown?.question == question && !isReading && !isAsking && !isSaving
            && !asksAgain && problem == nil
    }

    public var isSame: Bool { compared?.difference.isZero == true }

    // MARK: Reading

    private func changed(rereads: Bool) {
        figuresProblem = nil
        if rereads { read() } else { ask(after: pause ?? usualPause) }
    }

    /// Longer for a long list, where one answer takes the server about a second.
    private var usualPause: Duration {
        .milliseconds((list?.items.count ?? 0) > 1_000 ? 800 : 150)
    }

    private func read() {
        waiting?.cancel()
        watch?.cancel()
        listProblem = nil
        isReading = true
        // The server refuses it too, but in words for a program.
        if let day = readDay, day > today {
            isReading = false
            listProblem = Reconcile.future
            return
        }
        watch = writer.reads.watch(
            Reconcile.List.request(account.id, through: readDay), as: Reconcile.List.self
        ) { [weak self] in self?.take($0) }
    }

    private func take(_ answer: Result<Reconcile.List, PurserError>) {
        isReading = false
        switch answer {
        case .success(let list):
            self.list = list
            listProblem = nil
            ask(after: .zero)
        case .failure(let error): listProblem = words(error)
        }
    }

    /// Reads the list again although nothing told of a change.
    private func reread() async {
        isReading = true
        let request = Reconcile.List.request(account.id, through: readDay)
        let day = readDay
        let answer = await Result<Reconcile.List, PurserError>.reading {
            try await writer.client.get(request, as: Reconcile.List.self)
        }
        // Another day was chosen meanwhile, and is being read.
        guard let answer, day == readDay else { return }
        take(answer)
    }

    public func tryAgain() {
        figuresProblem = nil
        if list == nil || listProblem != nil || isReading { return read() }
        Task { await reread() }
    }

    private func ask(after pause: Duration) {
        waiting?.cancel()
        waiting = Task { [weak self] in
            try? await Task.sleep(for: pause)
            // A question that is on its way is not cancelled by the next change: the server would
            // go on with it, beside the next one.
            if !Task.isCancelled { Task { await self?.ask() } }
        }
    }

    /// One question at a time: several would queue on the server.
    private func ask() async {
        guard let question, !isReading else { return }
        if isAsking {
            asksAgain = true
            return
        }
        isAsking = true
        let answer = await Result<Reconcile.Figures, PurserError>.reading {
            try await writer.reconcile(question, dryRun: true)
        }
        isAsking = false
        let isStale = asksAgain
        asksAgain = false
        switch answer {
        case .success(let figures)?:
            shown = (question, figures)
            hasReread = false
            if !isStale { figuresProblem = nil }
        case .failure(let error)? where !isStale: await refused(error, question)
        default: break
        }
        if isStale { ask(after: .zero) }
    }

    private func refused(_ error: PurserError, _ question: Reconcile.Question) async {
        guard question.isRefusedForItem(error) else {
            figuresProblem = words(error)
            return
        }
        if hasReread {
            figuresProblem = Reconcile.listChanged
            return
        }
        hasReread = true
        await reread()
    }

    private func words(_ error: PurserError) -> String {
        if case .refused(422, _, let message, _, _) = error, message.contains("in the future") {
            return Reconcile.future
        }
        return ErrorWords(error).sentence
    }

    // MARK: Saving

    /// What was on screen when the button was pressed.
    public struct Confirmed: Sendable {
        let question: Reconcile.Question
        let difference: Money
    }

    /// `difference` is the one the button names. Done names none: the two sides are the same.
    public func confirm(_ difference: Money? = nil) throws -> Confirmed {
        let difference = difference ?? .zero
        guard isCurrent, let shown, shown.figures.difference == difference else {
            throw CancellationError()
        }
        return Confirmed(question: shown.question, difference: difference)
    }

    /// Makes the call that was confirmed, whatever changed on screen since. Says what was done.
    public func save(_ confirmed: Confirmed, _ values: Values) async throws -> String {
        let question = confirmed.question
        // A change that was sent before this one can have moved the figures.
        if let shown, shown.question == question,
            shown.figures.difference != confirmed.difference
        {
            throw ListChanged()
        }
        isSaving = true
        defer { isSaving = false }
        do {
            let done = try await writer.reconcile(question, dryRun: false)
            watch?.cancel()
            return done.result(values, currency: account.currency)
        } catch {
            guard question.isRefusedForItem(error) else { throw error }
            await reread()
            throw ListChanged()
        }
    }

    struct ListChanged: LocalizedError {
        var errorDescription: String? { Reconcile.listChanged }
    }

    // MARK: Words

    public func money(_ money: Money?, _ values: Values) -> String {
        values.nonzeroMoney(money, currency: account.currency)
    }

    public func day(_ day: LedgerDay?, _ values: Values) -> String {
        values.day(day, .inYear(of: today))
    }

    /// Over the list, or in its place.
    public func listWords(_ values: Values) -> String {
        guard let list else { return "" }
        let day = day(list.asOf, values)
        return list.items.isEmpty
            ? "No transactions to clear on or before \(day)."
            : "\(list.items.count.formatted()) dated on or before \(day)"
    }

    public func spoken(_ item: Reconcile.Item, _ values: Values) -> String {
        "The figure includes \(item.name), \(day(item.date, values)), "
            + values.spokenNonzeroMoney(item.amount, currency: account.currency)
    }

    /// What VoiceOver reads when the figures change.
    public func spokenDifference(_ values: Values) -> String? {
        guard let compared else { return nil }
        return compared.difference.isZero
            ? "Same"
            : "Difference "
                + values.spokenNonzeroMoney(compared.difference, currency: account.currency)
    }
}
