import Foundation
import Observation
import PurserAPI

/// One import, from the file to what became of it: file, preview, the steps that need the person,
/// Review, one import, its result.
///
/// The import sends what the last preview counted and nothing else (`Counted`): the same bytes,
/// read once, and the same choices. After a change there is no import until the server has counted
/// anew. It is sent once. When its answer is lost, nobody is asked to send it again: the server is
/// asked what it has, with a preview, which writes nothing (`lookBack`).
@MainActor @Observable public final class ImportFlow {
    /// A request, and what the server said that exactly it would do.
    struct Counted {
        let request: ImportRequest
        let submission: ImportSubmission
        let preview: ImportPreview
        /// The accounts to create that were there already, and are targets now.
        var made: [String: String] = [:]
        /// How many imports had ended when it was asked for.
        let after: Int
    }

    /// Choices the server refuses, for as long as they are the choices.
    struct Refusal {
        let request: ImportRequest
        let sentence: String
        let step: ImportStep
    }

    // MARK: State

    public private(set) var source: ImportSource?
    public internal(set) var step = ImportStep.file
    /// The first look at a file is on its way.
    public private(set) var isReading = false
    public private(set) var problem: ImportProblem?
    /// The columns of a CSV file whose layout the server does not know.
    public private(set) var unknownColumns: [String]?
    public private(set) var columns: [String: String] = [:]
    /// `mdy` or `dmy`.
    public private(set) var dateOrder = "mdy"

    /// The file as the server first described it.
    public private(set) var base: ImportPreview?
    /// The request the server suggested.
    private(set) var start = ImportRequest()
    public private(set) var request = ImportRequest()
    private(set) var counted: Counted?
    public private(set) var isCounting = false
    private(set) var refusal: Refusal?
    /// A count without an answer.
    public private(set) var countFailure: ErrorWords?

    public private(set) var isImporting = false
    /// Why the server refused the import, which then wrote nothing.
    public private(set) var importRefusal: String?
    public private(set) var doubt: ImportDoubt?
    /// How the import's answer was lost.
    public private(set) var loss: ErrorWords?
    public private(set) var outcome: ImportOutcome?

    /// Accounts of the file whose new account an earlier import had made, and its path.
    private(set) var made: [String: String] = [:]
    /// The names of new accounts as they are typed.
    var naming: [String: ImportNaming] = [:]
    public var accountFilter = ""
    public var showsOnlyNeeds = false
    public var showsClosed = true
    public var categoryFilter = ""
    /// Nil shows every group.
    public var categoryGroup: ImportCategoryGroup?

    /// The accounts and categories Purser has.
    public private(set) var known: [ImportPurserAccount] = []
    public private(set) var categories = CategoryList()
    var knownCategories: Set<String> = []
    var names = PathNames([(path: String, name: String)]())

    let session: AppSession
    @ObservationIgnored private let clock: any Clock<Duration>
    @ObservationIgnored private var watches: [Watch] = []
    /// The look at the file, or the count, that is on its way. Only the newest is listened to.
    @ObservationIgnored private var asking: Task<Void, Never>?
    /// The count on its way goes to another step when it is done.
    @ObservationIgnored private var leadsOn = false
    /// The import whose answer was lost, until it is known what became of it.
    @ObservationIgnored private var doubted: Counted?
    @ObservationIgnored private var isClosed = false
    /// An import has ended that may have changed the ledger. It is called also when the window has
    /// closed.
    @ObservationIgnored public var mayHaveWritten: @MainActor () -> Void = {}

    /// The file whose import was sent and lost, and which the server may still be at.
    public var lostName: String? { doubted?.submission.source.name }

    // MARK: Life

    public convenience init(session: AppSession) {
        self.init(session: session, clock: .continuous)
    }

    init(session: AppSession, clock: any Clock<Duration>) {
        self.session = session
        self.clock = clock
        readLists()
    }

    private func readLists() {
        guard let reads = session.reads else { return }
        // Closed and hidden ones too: a file may be older than either.
        let accounts = APIRequest.get(
            "/accounts", query: [("include_hidden", "true"), ("include_closed", "true")])
        watches = [
            reads.watch(accounts, as: [Components.Schemas.AccountOut].self) { [weak self] in
                if let accounts = try? $0.get() {
                    self?.known = accounts.map(ImportPurserAccount.init)
                }
            },
            reads.watch(.get("/categories"), as: [Components.Schemas.AccountOut].self) {
                [weak self] in
                if let categories = try? $0.get() { self?.take(categories) }
            },
        ]
    }

    /// The window has closed: nothing of the file is kept. An import that was sent runs to its end
    /// first.
    public func close() {
        isClosed = true
        if !isImporting { forget() }
        watches = []
    }

    /// Back to choosing a file. An import that was lost is not forgotten: the same file may come
    /// again while the server is still at it.
    public func reset() {
        guard !isLocked else { return }
        asking?.cancel()
        clear()
        source = nil
        columns = [:]
        dateOrder = "mdy"
    }

    private func forget() {
        forgetLoss()
        reset()
    }

    private func forgetLoss() {
        doubt = nil
        loss = nil
        doubted = nil
    }

    private func clear() {
        isReading = false
        problem = nil
        unknownColumns = nil
        base = nil
        start = ImportRequest()
        request = ImportRequest()
        counted = nil
        isCounting = false
        refusal = nil
        countFailure = nil
        importRefusal = nil
        outcome = nil
        naming = [:]
        made = [:]
        accountFilter = ""
        categoryFilter = ""
        showsOnlyNeeds = false
        showsClosed = true
        categoryGroup = nil
        step = .file
    }

    /// Leaving now would lose choices, or the answer to an import.
    public var isUnfinished: Bool {
        if isImporting || (doubt != nil && outcome == nil) { return true }
        guard base != nil, outcome == nil else { return false }
        return !isNothingNew
    }

    /// Nothing may be changed: the import is on its way, or it is not known whether it went in.
    public var isLocked: Bool {
        switch doubt {
        case .checking, .unknown: true
        case nil, .absent: isImporting
        }
    }

    // MARK: The file

    /// A file that was chosen or dropped. While another one is imported it is not taken.
    public func choose(_ url: URL) {
        guard !isLocked else { return }
        reset()
        isReading = true
        asking = Task { [weak self] in
            let found = await Self.read(url)
            guard let self, !Task.isCancelled else { return }
            switch found {
            case .success(let source): take(source)
            case .failure(let error):
                isReading = false
                problem = ImportProblem(
                    "This file cannot be imported as it is", ErrorWords(error).sentence)
            }
        }
    }

    @concurrent private static func read(_ url: URL) async -> Result<ImportSource, any Error> {
        Result { try ImportSource.read(url) }
    }

    public func paste(_ text: String) {
        guard !isLocked else { return }
        reset()
        take(ImportSource(pasted: text))
    }

    func take(_ source: ImportSource) {
        if doubted?.submission.source.content != source.content { forgetLoss() }
        self.source = source
        look()
    }

    /// Reads the file's dates in the other order. Choices that still fit the file stay.
    public func readDates(as order: String) {
        guard !isLocked, order != dateOrder else { return }
        dateOrder = order
        look(keeping: base == nil ? nil : request)
    }

    public func use(columns: [String: String]) {
        self.columns = columns
        look()
    }

    /// The file's last look had no answer.
    public func lookAgain() { look() }

    /// Two previews: the file as it is, for the request the server suggests, and that request, so
    /// that every step shows the server's answer for what will be sent.
    private func look(keeping kept: ImportRequest? = nil) {
        guard let source else { return }
        asking?.cancel()
        clear()
        isReading = true
        asking = Task { [weak self] in
            await self?.look(at: source, keeping: kept)
            if !Task.isCancelled { self?.isReading = false }
        }
    }

    private func look(at source: ImportSource, keeping kept: ImportRequest?) async {
        let base: ImportPreview
        do {
            let answer = try await send(submission(nil))
            guard !Task.isCancelled else { return }
            if let columns = Self.unknownColumns(in: answer) {
                unknownColumns = columns
                return
            }
            base = try Self.preview(answer)
        } catch {
            if !Task.isCancelled { problem = ImportProblem(error, kind: source.kind) }
            return
        }
        let start = ImportRequest(suggestedBy: base)
        let request = kept.map { start.keeping($0, for: base) } ?? start
        do {
            let counted = try await count(request, for: base)
            guard !Task.isCancelled else { return }
            begin(base, start, counted.request)
            self.counted = counted
            made = counted.made
            step = firstStep(counted.preview)
        } catch {
            guard !Task.isCancelled else { return }
            guard let sentence = Self.refusal(error) else {
                problem = ImportProblem(error, kind: source.kind)
                return
            }
            // The suggestion leaves something open that the server refuses as it is.
            begin(base, start, request)
            refusal = Refusal(request: request, sentence: sentence, step: .accounts)
            step = .accounts
        }
    }

    private func begin(_ base: ImportPreview, _ start: ImportRequest, _ request: ImportRequest) {
        self.base = base
        self.start = start
        self.request = request
    }

    /// The first step with something for the person.
    private func firstStep(_ preview: ImportPreview) -> ImportStep {
        let differs = preview.accounts.contains { $0.cutoffCheck?.differs ?? false }
        if unresolvedAccounts > 0 || differs { return .accounts }
        if unplacedCategories > 0 { return .categories }
        let isMembers = !isAdministrator && base?.investmentAccounts.isEmpty == false
        if missingSymbols > 0 || isMembers { return .investments }
        return .review
    }

    // MARK: Counting

    /// Changes the choices. A QIF or CSV file is counted again at once; a Quicken file, which is
    /// sent whole each time, when the person comes to Review or asks for it.
    public func change(_ change: (inout ImportRequest) -> Void) {
        guard !isLocked, base != nil else { return }
        var new = request
        change(&new)
        guard new != request else { return }
        request = new
        importRefusal = nil
        countFailure = nil
        asking?.cancel()
        isCounting = false
        if refusal?.request != new { refusal = nil }
        if source?.kind != .quicken, counted?.request != new { count(after: .milliseconds(300)) }
    }

    /// Counts the choices as they are now.
    public func countAgain() {
        guard !isLocked else { return }
        count()
    }

    /// `then` is where a count leads that the server gives.
    private func count(after pause: Duration = .zero, then next: ImportStep? = nil) {
        guard let base else { return }
        asking?.cancel()
        isCounting = true
        leadsOn = next != nil
        countFailure = nil
        let request = request
        let asked = step
        asking = Task { [weak self, clock] in
            if pause > .zero { try? await clock.sleep(for: pause) }
            guard !Task.isCancelled else { return }
            do {
                let counted = try await self?.count(request, for: base)
                guard let self, let counted, !Task.isCancelled else { return }
                isCounting = false
                refusal = nil
                importRefusal = nil
                self.request = counted.request
                self.counted = counted
                made.merge(counted.made) { _, new in new }
                if let next { step = next }
            } catch {
                guard let self, !Task.isCancelled else { return }
                isCounting = false
                refused(error, request: request, at: asked)
            }
        }
    }

    /// Counts a request, and when its preview says that something is missing, the request with it:
    /// a feed's months would be booked twice without its cutoff, and a card's amounts reversed
    /// without the flip. It ends: an account is found once, and given options once.
    private func count(
        _ request: ImportRequest, for base: ImportPreview
    ) async throws -> Counted {
        var request = request
        var made: [String: String] = [:]
        while true {
            let submission = submission(request.toSend(for: base))
            let after = session.imports.ended
            let preview = try Self.preview(try await send(submission))
            // The file may be gone.
            try Task.checkCancellation()
            let full = request.completed(by: preview)
            guard full != request else {
                return Counted(
                    request: request, submission: submission, preview: preview, made: made,
                    after: after)
            }
            made.merge(request.alreadyMade(in: preview)) { _, new in new }
            request = full
        }
    }

    /// The person goes elsewhere than where the count on its way leads.
    private func stopLeading() {
        guard isCounting, leadsOn else { return }
        asking?.cancel()
        isCounting = false
        leadsOn = false
        if source?.kind != .quicken { count() }
    }

    private func refused(_ error: any Error, request: ImportRequest, at asked: ImportStep) {
        guard let sentence = Self.refusal(error) else {
            countFailure = ErrorWords(error)
            return
        }
        // On the step whose choice the sentence names, when it is an earlier one.
        let named = source?.kind == .quicken ? stepNamed(in: sentence) : nil
        refusal = Refusal(request: request, sentence: sentence, step: named ?? asked)
        if let named { step = named }
    }

    /// Whether the numbers on Review are those of another request than the one that is chosen, or
    /// from before another import.
    public var isStale: Bool {
        counted?.request != request || counted?.after != session.imports.ended
    }

    /// An import that was sent from a window since closed has not ended.
    public var waitsForAnotherImport: Bool { !isImporting && session.imports.isRunning }

    // MARK: Going from step to step

    public var steps: [ImportStep] { ImportStep.of(base) }

    public var canGoBack: Bool { step != .file && outcome == nil && !isLocked && !isReading }

    public func goBack() {
        guard canGoBack else { return }
        let steps = steps
        let before = steps.last { $0.rawValue < step.rawValue } ?? .file
        before == .file ? reset() : go(to: before)
    }

    public var canContinue: Bool {
        guard base != nil, step != .file, step != .review, outcome == nil else { return false }
        if isReading || isCounting || isLocked || openRefusal?.step == step { return false }
        return switch step {
        case .accounts: unresolvedAccounts == 0
        case .categories: unplacedCategories == 0
        case .investments: missingSymbols == 0 && !createsForbiddenAccounts
        case .file, .review: false
        }
    }

    public func goOn() {
        guard canContinue else { return }
        go(to: steps.first { $0.rawValue > step.rawValue } ?? .review)
    }

    /// A step that was there before, or that Review names.
    public func go(to next: ImportStep) {
        guard base != nil, next != .file, !isLocked, outcome == nil else { return }
        countFailure = nil
        if next != .review { stopLeading() }
        guard next == .review, isStale else {
            step = next
            return
        }
        count(then: .review)
    }

    // MARK: Importing

    public var canImport: Bool {
        guard step == .review, let counted, !isStale, !isCounting, !isLocked, outcome == nil,
            !session.imports.isRunning
        else { return false }
        return openRefusal == nil && importRefusal == nil && holds.isEmpty
            && counted.preview.hasAnythingToDo
    }

    /// Sends what was counted, once.
    public func importNow() {
        guard canImport, let counted else { return }
        isImporting = true
        let before = doubted
        // Not `weak`, and never cancelled: what was sent is followed to its end.
        Task {
            // An import whose answer was lost may have gone in since the last look.
            if let before {
                doubt = .checking
                switch await count(before.submission) {
                case .success(let preview) where !preview.hasAnythingToDo:
                    return landed(preview)
                case .failure(let error):
                    isImporting = false
                    doubt = .unknown(ErrorWords(error))
                    if isClosed { forget() }
                    return
                case .success:
                    if isClosed {
                        isImporting = false
                        return forget()
                    }
                    doubt = nil
                }
            }
            await commit(counted)
        }
    }

    private func commit(_ counted: Counted) async {
        do {
            guard let client = session.client else { throw PurserError.signedOut("") }
            session.imports.begin()
            defer { session.imports.end() }
            let answer = try await client.send(counted.submission.commit())
            if Self.isRefusal(answer.status), let error = PurserError(answer) {
                isImporting = false
                if isClosed { return forget() }
                // The refusal is of this one; the server may still be at one that was lost before.
                if doubted != nil { doubt = .absent }
                importRefusal = Self.refusal(error) ?? ErrorWords(error).sentence
                return
            }
            let result = try answer.accepted().decode(ImportResult.self)
            let report = ImportReport(
                result, leftOut: leftOutInvestments, known: await knownNow(result, client),
                currencies: currencies(of: counted.preview, counted.request),
                values: session.values)
            finish(.report(report))
        } catch {
            isImporting = false
            mayHaveWritten()
            if isClosed { return forget() }
            loss = ErrorWords(error)
            doubted = counted
            await lookBack()
        }
    }

    /// Asks what Purser has of an import whose answer was lost, now and a few times more, because
    /// the server finishes an import whose connection is gone.
    private func lookBack() async {
        guard let doubted else { return }
        doubt = .checking
        var failure: (any Error)?
        for pause in Self.looks {
            if pause > .zero { try? await clock.sleep(for: pause) }
            // The window closed meanwhile.
            guard self.doubted != nil else { return }
            switch await count(doubted.submission) {
            case .success(let preview):
                guard self.doubted != nil else { return }
                if !preview.hasAnythingToDo { return landed(preview) }
                failure = nil
                // After a change since, such as other dates, what is chosen now has its own count.
                guard let base, submission(request.toSend(for: base)) == doubted.submission else {
                    continue
                }
                counted = Counted(
                    request: doubted.request, submission: doubted.submission, preview: preview,
                    after: session.imports.ended)
            case .failure(let error): failure = error
            }
        }
        guard self.doubted != nil else { return }
        doubt = failure.map { .unknown(ErrorWords($0)) } ?? .absent
    }

    static let looks: [Duration] = [.zero, .seconds(10), .seconds(30), .seconds(60)]

    /// Asks again whether the import went in.
    public func checkAgain() {
        guard doubted != nil, doubt != .checking, !isImporting else { return }
        doubt = .checking
        Task { await lookBack() }
    }

    private func landed(_ preview: ImportPreview) {
        finish(
            .landed(
                preview.accounts.filter { $0.counts.skippedDedup > 0 }.map {
                    ImportReview.AccountLine(
                        id: $0.name, name: $0.label,
                        numbers: [session.values.number($0.counts.skippedDedup)])
                }))
    }

    private func finish(_ outcome: ImportOutcome) {
        isImporting = false
        doubt = nil
        doubted = nil
        mayHaveWritten()
        // Every page may show what is new.
        session.reads?.refreshAll()
        if isClosed { return forget() }
        self.outcome = outcome
        // The file has done its work.
        counted = nil
    }

    /// The accounts as they are after the import, for those it made. Without an answer the result
    /// has one line less.
    private func knownNow(
        _ result: ImportResult, _ client: PurserClient
    ) async -> [ImportPurserAccount] {
        guard !result.accountsCreated.isEmpty else { return known }
        let now = try? await client.get(
            .get("/accounts", query: [("include_hidden", "true"), ("include_closed", "true")]),
            as: [Components.Schemas.AccountOut].self)
        return now?.map(ImportPurserAccount.init) ?? known
    }

    // MARK: Asking the server

    private func submission(_ request: ImportRequest?) -> ImportSubmission {
        ImportSubmission(
            source: source!, dateOrder: dateOrder, columns: columns.isEmpty ? nil : columns,
            request: request)
    }

    private func send(_ submission: ImportSubmission) async throws -> APIAnswer {
        guard let client = session.client else { throw PurserError.signedOut("") }
        return try await client.send(submission.preview())
    }

    private func count(_ submission: ImportSubmission) async -> Result<ImportPreview, any Error> {
        do { return .success(try Self.preview(try await send(submission))) } catch {
            return .failure(error)
        }
    }

    private func take(_ categories: [Components.Schemas.AccountOut]) {
        self.categories = CategoryList(
            categories: categories, accounts: [], account: nil, offer: .init(transfers: false))
        knownCategories = Set(categories.map(\.path))
        names = PathNames(categories)
    }
}
