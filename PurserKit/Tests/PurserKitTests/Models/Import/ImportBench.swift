import Foundation
import Synchronization
import Testing

@testable import PurserKit

/// An import over the synthetic household that remembers what was sent, with a clock of its own.
@MainActor final class ImportBench {
    enum Loss {
        /// The import goes in, and its answer does not come.
        case after
        /// The connection drops before the server has it.
        case before
    }

    private final class Log: Sendable {
        let sent = Mutex<[(call: String, request: APIRequest)]>([])
        let loss = Mutex<Loss?>(nil)
        let refusal = Mutex<Int?>(nil)
        let previewsFail = Mutex(false)
        let options = Mutex<ImportOptionsRule?>(nil)
    }

    let flow: ImportFlow
    let clock = TestClock()
    let session: AppSession
    private let log = Log()
    private let direct: SyntheticBackend.Handler

    init(scene: SyntheticScene? = nil) async throws {
        let household = SyntheticBackend(rows: 200, scene: scene)
        direct = try #require(household.handler(of: "/import/csv"))
        for kind in ["csv", "qif", "quicken"] {
            for (path, call) in [
                ("/import/\(kind)/preview", "preview"), ("/import/\(kind)", "import"),
            ] {
                let answer = try #require(household.handler(of: path))
                household.answer(path) { [log] request in
                    log.sent.withLock { $0.append((call, request)) }
                    let lost = PurserError.unreachable("The network connection was lost.")
                    if call == "preview" {
                        if log.previewsFail.withLock({ $0 }) { throw lost }
                        if let rule = log.options.withLock({ $0 }) {
                            return try rule.preview(request, answer)
                        }
                        return try answer(request)
                    }
                    if let status = log.refusal.withLock({ $0 }) {
                        throw SyntheticRefusal(status: status, sentence: "The books are closed.")
                    }
                    let loss = log.loss.withLock { $0 }
                    if loss == .before { throw lost }
                    let rule = log.options.withLock { $0 }
                    let result = try answer(rule?.recorded(request) ?? request)
                    if loss == .after { throw lost }
                    return result
                }
            }
        }
        session = AppSession(household: household)
        session.start()
        flow = ImportFlow(session: session, clock: clock)
        await eventually("the lists") { [session, flow] in
            session.person != nil && !flow.known.isEmpty && !flow.knownCategories.isEmpty
        }
    }

    /// From now on the bank's export meets a feed, or a card, in the accounts that `rule` names.
    func suggestOptions(_ rule: ImportOptionsRule) { log.options.withLock { $0 = rule } }
    func lose(_ loss: Loss?) { log.loss.withLock { $0 = loss } }
    func refuse(_ status: Int?) { log.refusal.withLock { $0 = status } }
    func failPreviews(_ fails: Bool) { log.previewsFail.withLock { $0 = fails } }

    /// What was sent and lost reaches the server after all.
    func finishLate() async throws {
        let request = try #require(sent("import").last)
        _ = try direct(request)
    }

    func sent(_ call: String) -> [APIRequest] {
        log.sent.withLock { $0.filter { $0.call == call }.map(\.request) }
    }

    func open(_ file: String) async throws {
        flow.take(try ImportSource(name: file, bytes: SyntheticImport.bytes(of: file)))
        await settled()
    }

    /// The bank's export, as far as Review.
    func bankFile() async throws {
        try await open("Example Bank export.csv")
        flow.choose(.account(path: "assets.savings"), for: try #require(flow.base?.accounts.first))
        await counted()
        flow.goOn()
        #expect(flow.step == .review)
    }

    func settled() async {
        await eventually("an answer") { [flow] in !flow.isReading && !flow.isCounting }
    }

    /// The count that follows a change, after its short wait.
    func counted() async {
        await clock.pass(.milliseconds(300))
        await settled()
    }

    func report() async throws -> ImportReport {
        await eventually("the result") { [flow] in flow.outcome != nil }
        guard case .report(let report) = flow.outcome else {
            throw ImportFileError("There is no report: \(String(describing: flow.outcome))")
        }
        return report
    }

    /// One import was sent, and it is the last preview before it, to the byte. An upload has a mark
    /// of its own each time, so of one only the parts are compared.
    func expectOneImportOfWhatWasCounted(_ location: SourceLocation = #_sourceLocation) throws {
        let calls = log.sent.withLock { $0 }
        let index = try #require(calls.firstIndex { $0.call == "import" }, sourceLocation: location)
        #expect(calls.count { $0.call == "import" } == 1, sourceLocation: location)
        let before = try #require(index > 0 ? calls[index - 1] : nil, sourceLocation: location)
        #expect(before.call == "preview", sourceLocation: location)
        #expect(
            Self.unmarked(before.request) == Self.unmarked(calls[index].request),
            sourceLocation: location)
    }

    private static func unmarked(_ request: APIRequest) -> Data? {
        guard case .data(var body, let type) = request.body else { return nil }
        if let mark = type.split(separator: "boundary=").last, type.hasPrefix("multipart") {
            while let range = body.range(of: Data(mark.utf8)) { body.removeSubrange(range) }
        }
        return body
    }
}

/// What the server adds to an answer, by the account that one account of the file goes to: the cutoff
/// of a bank feed, and whether the signs look reversed. It suggests options only for an account that
/// the request has a target and no options for, and a cutoff only for an account it is mapped to,
/// not for one to create (`_suggested_options` of the server).
struct ImportOptionsRule: Sendable {
    var feeds: [String: String] = [:]
    var reversed: Set<String> = []
    /// Types of an account to create whose signs are reversed: the server says so only by
    /// suggesting the flip, since it judges them by the type the file gives.
    var reversedNew: Set<String> = []
    /// Accounts an earlier import made, by the name a new one would have.
    var made: [String: String] = [:]
    /// The account of the file, where the recorded requests send it, and their date order when
    /// there is only one.
    var name = ImportAccount.unnamed
    var recordedTarget = "assets.savings"
    var recordedOrder: String?

    private func members(_ request: APIRequest) throws -> [String: JSONValue] {
        guard case .data(let body, _) = request.body else { return [:] }
        return try Coding.decoder.decode([String: JSONValue].self, from: body)
    }

    /// The same file to where it was recorded, without options for the account.
    func recorded(_ request: APIRequest) throws -> APIRequest {
        var members = try members(request)
        if let recordedOrder { members["date_format"] = .string(recordedOrder) }
        if var map = members["account_map"]?.members, let target = map[name], target != .null {
            map[name] = .string(recordedTarget)
            members["account_map"] = .object(map)
            var options = members["account_options"]?.members ?? [:]
            options.removeValue(forKey: name)
            members["account_options"] = .object(options)
        }
        return APIRequest(
            method: request.method, path: request.path,
            body: .data(
                try Coding.encoder.encode(JSONValue.object(members)),
                contentType: "application/json"))
    }

    func preview(
        _ request: APIRequest, _ answer: SyntheticBackend.Handler
    ) throws -> APIAnswer {
        let given = try members(request)
        let answered = try answer(recorded(request))
        guard var body = try answered.decode(JSONValue.self).members,
            var accounts = body["accounts"]?.items,
            let index = accounts.firstIndex(where: { $0["name"]?.string == name }),
            var account = accounts[index].members, var counts = account["counts"]?.members,
            var suggested = body["suggested_request"]?.members,
            let target = given["account_map"]?[name] ?? suggested["account_map"]?[name]
        else { return answered }
        let found = target["create"]?["name"]?.string.flatMap { made[$0] }
        let path = target.string ?? found
        let newType = path == nil ? target["create"]?["type"]?.string : nil
        guard path != nil || newType != nil else { return answered }
        let options = given["account_options"]?[name]
        let isSuspect = path.map(reversed.contains) ?? false
        let isReversed = isSuspect || newType.map(reversedNew.contains) ?? false
        account["sign"] = ["suspect": .bool(isSuspect)]
        account["found_created"] = found.map(JSONValue.string) ?? .null
        if options?["cutoff"]?.string != nil {
            counts["skipped_cutoff"] = 2
            account["counts"] = .object(counts)
            body["new_transactions"] = 1
        }
        accounts[index] = .object(account)
        body["accounts"] = .array(accounts)
        var all = suggested["account_options"]?.members ?? [:]
        let feed = target.string.flatMap { feeds[$0] }
        if let options {
            all[name] = options
        } else if feed != nil || isReversed {
            all[name] = [
                "cutoff": feed.map(JSONValue.string) ?? .null, "invert": .bool(isReversed),
                "uncleared": .null,
            ]
        }
        suggested["account_options"] = .object(all)
        body["suggested_request"] = .object(suggested)
        return .synthetic(try Coding.encoder.encode(JSONValue.object(body)), status: 200)
    }
}
