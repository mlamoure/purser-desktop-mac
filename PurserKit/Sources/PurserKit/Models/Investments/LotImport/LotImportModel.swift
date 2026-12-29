import Foundation
import Observation
import PurserAPI

/// Import Lots: a broker's file of one account's lots. The server reads the file and says what the
/// import would do; that preview, and nothing else, is what is imported.
///
/// The import is sent once. When its answer is lost it is not sent again: the server is asked what
/// it has, with another preview, which writes nothing (`lookBack`).
@MainActor @Observable public final class LotImportModel {
    public let account: String
    /// The holding the sheet was opened from: offered for a file that names none.
    private let offered: String?

    /// The name of the file.
    public private(set) var fileName: String?
    private var request = LotImportRequest()
    private var preview: Preview?
    private var problem: LotImportProblem?
    /// The file's columns, once the server could not find them all.
    private var file: LotFileColumns?
    private var isMapping = false
    /// The columns as they are chosen in the pop-ups.
    public private(set) var chosen: [LotField: String] = [:]
    /// One symbol for every row, as typed.
    public var symbol = ""
    public private(set) var notice: String?
    /// What the import did.
    public private(set) var outcome: String?

    /// The file is being read by the server.
    public private(set) var isReading = false
    public private(set) var isImporting = false
    /// The import whose answer was lost, until the server says that it went in.
    private var doubted: Preview?
    public private(set) var isChecking = false
    /// The server was asked for a while and does not have the lots. It may still be at them.
    private var isNotInYet = false

    /// What the server said it would do with a file.
    private struct Preview {
        /// As it was asked.
        let request: LotImportRequest
        let capture: LotCapture

        /// The same with the day of the preview. Without one the server takes its today, and the
        /// hash does not tell it that this is another day now.
        var dated: LotImportRequest {
            var dated = request
            if let day = LedgerDay(capture.asOf) { dated.asOf = day }
            return dated
        }

        /// The holdings that an import of it leaves out.
        var refused: [String] {
            capture.symbols.filter { !$0.conflicts.isEmpty }.map(\.symbol)
        }
    }

    @ObservationIgnored private let session: AppSession
    @ObservationIgnored private let client: PurserClient
    @ObservationIgnored private let clock: any Clock<Duration>
    /// Only the answer to the latest question counts.
    @ObservationIgnored private var latest = 0

    /// An import was sent that may have written: it went in, or its answer was lost. It is called
    /// also when the sheet has closed.
    @ObservationIgnored public var mayHaveWritten: @MainActor () -> Void = {}

    /// Nil without a server.
    public init?(
        account: String, symbol: String? = nil, session: AppSession,
        clock: any Clock<Duration> = ContinuousClock()
    ) {
        guard let client = session.client else { return nil }
        self.account = account
        offered = symbol
        self.session = session
        self.client = client
        self.clock = clock
    }

    public var accountName: String {
        session.accounts.first { $0.id == account }?.name ?? ""
    }

    // MARK: The file

    /// The server's limit on the text of a file.
    private static let mostCharacters = 5_000_000
    static let tooLarge =
        "This file is too large to import at once. Split it by symbol."

    /// Nothing can be chosen while an import is on its way or in doubt, nor after it.
    public var isLocked: Bool {
        isImporting || outcome != nil || (doubted != nil && !isNotInYet)
    }

    /// Reads a file that was chosen or dropped, and asks what it would do.
    public func choose(_ url: URL) {
        guard !isLocked else { return }
        let name = url.lastPathComponent
        do {
            let isScoped = url.startAccessingSecurityScopedResource()
            let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
            if isScoped { url.stopAccessingSecurityScopedResource() }
            // Before it is read.
            guard size ?? 0 <= Self.mostCharacters else { return refuse(name, Self.tooLarge) }
            guard case .text(let text) = try ImportSource.read(url).content else {
                return refuse(name, "This is not a CSV file.")
            }
            read(text, named: name)
        } catch {
            refuse(name, ErrorWords(error).sentence)
        }
    }

    private func forget(_ name: String) {
        latest += 1
        fileName = name
        (isReading, isMapping) = (false, false)
        (preview, problem, file, notice) = (nil, nil, nil, nil)
        chosen = [:]
        symbol = ""
        request.content = ""
        request.columns = nil
        request.symbol = ""
    }

    private func refuse(_ name: String, _ sentence: String) {
        forget(name)
        problem = .message(sentence)
    }

    func read(_ text: String, named name: String) {
        guard !isLocked else { return }
        forget(name)
        request.content = text
        ask()
    }

    // MARK: The choices

    public var dates: LotDateOrder {
        get { request.dates }
        set { change { $0.dates = newValue } }
    }

    /// The day the file is of: today until another is chosen. With a preview it is the preview's,
    /// also after midnight.
    public var asOf: LedgerDay? { request.asOf ?? previewDay ?? session.today }
    private var previewDay: LedgerDay? {
        // A file that is known is of the day it went in, whatever is asked.
        preview.flatMap { $0.capture.retry ? nil : LedgerDay($0.capture.asOf) }
    }

    public func choose(asOf day: LedgerDay) {
        // A day to come is not sent: the field says why.
        if let today = session.today, day > today { return }
        guard day != asOf else { return }
        change(asksAnyway: true) { $0.asOf = day == session.today ? nil : day }
    }

    public var isPartial: Bool {
        get { request.isPartial }
        set { change { $0.isPartial = newValue } }
    }

    private func change(
        asksAnyway: Bool = false, _ change: (inout LotImportRequest) -> Void
    ) {
        guard !isLocked else { return }
        let before = request
        change(&request)
        guard asksAnyway || request != before else { return }
        notice = nil
        if !request.content.isEmpty { ask() }
    }

    // MARK: The preview

    /// Asks what the file would do.
    private func ask() {
        latest += 1
        let (number, request) = (latest, request)
        isReading = true
        (preview, problem) = (nil, nil)
        // What is asked now is another import.
        (doubted, isNotInYet) = (nil, false)
        Task {
            let answer = await look(request)
            guard number == latest else { return }
            isReading = false
            switch answer {
            case .success(let capture): show(capture, of: request)
            case .failure(let failure):
                problem = failure
                if case .columns(let found) = failure { startMapping(found) }
            }
        }
    }

    private enum Look {
        case success(LotCapture)
        case failure(LotImportProblem)
    }

    private func look(_ request: LotImportRequest) async -> Look {
        do {
            let answer = try await client.send(request.preview(into: account))
            guard (200..<300).contains(answer.status) else { return .failure(.init(answer)) }
            return .success(try answer.decode(LotCapture.self))
        } catch {
            return .failure(.message(ErrorWords(error).sentence))
        }
    }

    private func show(_ capture: LotCapture, of request: LotImportRequest) {
        isMapping = false
        preview = Preview(request: request, capture: capture)
        if let columns = request.columns { remembered = columns }
    }

    private var plan: LotPlan? {
        preview.map { LotPlan(capture: $0.capture, values: session.values) }
    }

    /// The server's preview, a line for each holding.
    public var rows: [TaxRow<LotPlanColumn>] {
        preview?.capture.retry == true ? [] : plan?.rows ?? []
    }
    public var notes: [String] { plan?.notes ?? [] }
    public var status: String? {
        isReading ? "Reading…" : plan?.status
    }

    public var problemWords: String? {
        switch problem {
        case .dates: LotImportProblem.pickDates
        case .message(let sentence): sentence
        case .columns, nil: nil
        }
    }

    // MARK: Columns

    /// Everything but the symbol was found: one is asked for, and no column.
    public var needsOnlySymbol: Bool {
        guard case .columns(let found) = problem, request.columns == nil else { return false }
        return found.missing == [LotField.symbol.rawValue]
    }
    public var showsColumns: Bool { isMapping && !needsOnlySymbol && file != nil }

    /// `Choose the columns for Symbol, Acquired and Shares.`
    public var columnsWords: String {
        let missing = file?.missing ?? []
        let asked = missing.filter { $0 != LotField.symbol.rawValue || oneSymbol.isEmpty }
        return "Choose the columns for \(LotField.list(asked.isEmpty ? missing : asked))."
    }

    public var fileColumns: [String] {
        var seen: Set<String> = []
        return (file?.columns ?? []).filter { seen.insert($0).inserted }
    }

    private func startMapping(_ found: LotFileColumns) {
        file = found
        isMapping = true
        symbol = request.symbol.isEmpty ? (needsOnlySymbol ? offered ?? "" : "") : request.symbol
        // What was chosen for this file, or else found in it, or else chosen the last time.
        let known = Set(found.columns)
        var all: [String: String] = [:]
        for map in [remembered, found.detected, request.columns ?? [:]] {
            all.merge(map.filter { known.contains($0.value) }) { $1 }
        }
        chosen = [:]
        for field in LotField.allCases { chosen[field] = all[field.rawValue] }
    }

    public func choose(_ column: String?, for field: LotField) {
        if column != nil || offersNone(for: field) { chosen[field] = column }
    }

    /// Whether a field can be left without a column. The server uses a column it found itself
    /// unless another is named, so that one can be changed and not left out.
    public func offersNone(for field: LotField) -> Bool {
        file?.detected[field.rawValue] == nil
    }

    /// A symbol for all the rows is asked for while no column has it.
    public var asksForSymbol: Bool { needsOnlySymbol || chosen[.symbol] == nil }
    private var oneSymbol: String {
        symbol.trimmingCharacters(in: .whitespaces).uppercased()
    }

    public var canPreview: Bool {
        guard !isReading, !isLocked else { return false }
        if needsOnlySymbol { return !oneSymbol.isEmpty }
        return chosen[.acquired] != nil && chosen[.shares] != nil
            && (chosen[.symbol] != nil || !oneSymbol.isEmpty)
    }

    /// Reads the file again with the columns or the symbol that were given.
    public func previewWithChoices() {
        guard canPreview else { return }
        if needsOnlySymbol {
            request.symbol = oneSymbol
        } else {
            let detected = file?.detected ?? [:]
            var columns: [String: String] = [:]
            for (field, column) in chosen where detected[field.rawValue] != column {
                columns[field.rawValue] = column
            }
            request.columns = columns
            request.symbol = chosen[.symbol] == nil ? oneSymbol : ""
        }
        ask()
    }

    public var canChangeColumns: Bool {
        preview != nil && request.columns != nil && file != nil && !isMapping && !isLocked
    }
    public func changeColumns() { if canChangeColumns { isMapping = true } }

    /// The columns chosen the last time for this account, on this Mac.
    private var remembered: [String: String] {
        get { session.preferences.dictionary(forKey: key) as? [String: String] ?? [:] }
        set { session.preferences.set(newValue, forKey: key) }
    }
    private var key: String { "lots.import.\(account)" }

    // MARK: The import

    /// `Import`, or `Import the Rest` when the server refuses a part. Nil while there is nothing to
    /// import.
    public var importTitle: String? {
        guard let plan, !plan.capture.retry, !isMapping, outcome == nil else { return nil }
        if !plan.hasRefused { return "Import" }
        return plan.clean > 0 ? "Import the Rest" : nil
    }

    public var canImport: Bool {
        importTitle != nil && !isReading && !isLocked && preview?.request == request
    }

    /// Sends what was previewed, once.
    public func importNow() {
        guard canImport, let preview else { return }
        isImporting = true
        notice = nil
        problem = nil
        // Not `weak`, and never cancelled: what was sent is followed to its end.
        Task {
            // One whose answer was lost may have gone in since the last look.
            if let doubted {
                switch await look(doubted.dated) {
                case .success(let now) where hasLanded(doubted, in: now):
                    return landed(doubted, in: now)
                case .success: break
                case .failure(let failure):
                    (isImporting, isNotInYet) = (false, false)
                    notice = Self.unknown(failure)
                    return
                }
            }
            await commit(preview)
        }
    }

    private func commit(_ preview: Preview) async {
        do {
            let answer = try await client.send(
                preview.dated.commit(
                    into: account, hash: preview.capture.planHash,
                    skippingRefused: !preview.refused.isEmpty))
            if ImportFlow.isRefusal(answer.status) {
                isImporting = false
                let detail = (try? answer.decode(JSONValue.self))?["detail"]
                if detail?["code"]?.stringValue == "preview_stale" {
                    // What was read is no longer what would happen: it is shown anew.
                    notice = "Changed since the preview. Check it again."
                    ask()
                } else {
                    problem = LotImportProblem(answer)
                }
                return
            }
            finish(try answer.accepted().decode(LotCapture.self))
        } catch {
            doubted = preview
            isImporting = false
            mayHaveWritten()
            await lookBack()
        }
    }

    private func finish(_ capture: LotCapture) {
        end(LotPlan(capture: capture, values: session.values).done)
    }

    private func end(_ words: String) {
        isImporting = false
        (doubted, isNotInYet) = (nil, false)
        notice = nil
        outcome = words
        mayHaveWritten()
        // Holdings, taxes and the account's own page all show its lots.
        session.reads?.refreshAll()
    }

    /// Asks what the server has of an import whose answer was lost, now and a few times more: it
    /// finishes an import whose connection is gone.
    private func lookBack() async {
        guard let doubted else { return }
        (isChecking, isNotInYet) = (true, false)
        defer { isChecking = false }
        notice = "The server's answer was lost. Checking whether the lots went in…"
        var failure: LotImportProblem?
        for pause in ImportFlow.looks {
            if pause > .zero { try? await clock.sleep(for: pause) }
            switch await look(doubted.dated) {
            case .success(let now):
                if hasLanded(doubted, in: now) { return landed(doubted, in: now) }
                failure = nil
                preview = Preview(request: doubted.request, capture: now)
            case .failure(let problem): failure = problem
            }
        }
        if let failure {
            notice = Self.unknown(failure)
        } else {
            isNotInYet = true
            notice =
                "The server's answer was lost, and the lots are not in yet. They may still go in: "
                + "check again before you import them."
        }
    }

    /// The same file is known, or the part of it that was not refused is the account's last list.
    /// That there is no such list now says only that another one came after it.
    private func hasLanded(_ sent: Preview, in now: LotCapture) -> Bool {
        now.retry || (now.repeatOf != nil && now.repeatOf != sent.capture.repeatOf)
    }

    private func landed(_ sent: Preview, in now: LotCapture) {
        var words = "The lots were imported, as of \(session.values.day(LedgerDay(now.asOf)))."
        // A file is known as such only once all of it went in.
        if !now.retry, !sent.refused.isEmpty {
            words += " Skipped \(sent.refused.joined(separator: ", "))."
        }
        end(words)
    }

    private static func unknown(_ failure: LotImportProblem) -> String {
        let reason =
            if case .message(let sentence) = failure { sentence } else {
                "The server could not read the file again."
            }
        return "Purser cannot say whether the lots went in. \(reason)"
    }

    /// The server could not be asked, or did not have the lots yet: the person can ask again.
    public var canCheckAgain: Bool { doubted != nil && !isChecking && !isImporting }
    public func checkAgain() {
        guard canCheckAgain else { return }
        Task { await lookBack() }
    }
}
