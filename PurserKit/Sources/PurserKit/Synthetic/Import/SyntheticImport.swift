import Foundation
import Synchronization

// Import's files and answers, recorded with `tests/ui/server/record_import.py`: for each file the
// previews of the requests a person comes by, its import, and what the same previews say after it.
// Another file, or a choice that was not recorded, is refused with a sentence that says so.

/// The recorded files, by name, and which of them were imported.
final class SyntheticImport: Sendable {
    struct Answer: Decodable, Sendable {
        let file: String
        let imports: Bool
        let after: Bool
        let order: String
        let columns: [String: String]?
        let request: JSONValue?
        let status: Int
        let answer: JSONValue
    }

    private struct Recording: Decodable {
        let answers: [Answer]
        let created: [JSONValue]
    }

    static let files = [
        "Example Bank export.csv", "Card export.csv", "Household.qif", "Household.quicken",
        "Member.quicken", "Notes.quicken",
    ]

    private let imported = Mutex<Set<String>>([])
    /// The answers to imports that are lost on the way, though the import went in.
    let losesAnswers: Bool

    init(losesAnswers: Bool) { self.losesAnswers = losesAnswers }

    /// A file's bytes. A Quicken file is a package; these are those of the file `data` in it.
    static func bytes(of file: String) throws -> Data {
        let name = file.replacingOccurrences(of: ".quicken", with: "-quicken.data")
        guard
            let url = Bundle.module.url(
                forResource: name, withExtension: nil, subdirectory: "Fixtures/Import")
        else { throw SyntheticRefusal(status: 500, sentence: "There is no file \(name).") }
        return try Data(contentsOf: url)  // local file
    }

    private static func recording() throws -> Recording {
        try Coding.decoder.decode(
            Recording.self, from: SyntheticBackend.fixture("Import/answers"))
    }

    func answer(_ request: APIRequest, imports: Bool) throws -> APIAnswer {
        let (content, order, columns, choices) = try Self.parts(of: request)
        guard let file = try Self.files.first(where: { try Self.bytes(of: $0) == content }) else {
            throw SyntheticRefusal(
                status: 422, sentence: "Synthetic data knows only its own files to import.")
        }
        let isIn = imported.withLock { $0.contains(file) }
        let found = try Self.recording().answers.first {
            $0.file == file && $0.imports == imports && $0.after == (isIn && !imports)
                && $0.order == order && $0.columns == columns
                && $0.request.map(Self.plain) == choices.map(Self.plain)
        }
        guard let found, !(imports && isIn) else {
            throw SyntheticRefusal(
                status: 501, sentence: "Synthetic data has no answer to these choices.")
        }
        if imports {
            imported.withLock { _ = $0.insert(file) }
            if losesAnswers { throw PurserError.unreachable("The network connection was lost.") }
        }
        return .synthetic(try Coding.encoder.encode(found.answer), status: found.status)
    }

    /// Choices without the flips that are none: to the server, no `invert` is a false one.
    private static func plain(_ choices: JSONValue) -> JSONValue {
        guard var members = choices.members, let options = members["account_options"]?.members
        else { return choices }
        members["account_options"] = .object(
            options.mapValues { option in
                guard var said = option.members, said["invert"] == false else { return option }
                said.removeValue(forKey: "invert")
                return .object(said)
            })
        return .object(members)
    }

    /// The accounts that imports made, as `GET /accounts` lists them afterwards.
    func created() throws -> [JSONValue] {
        let files = imported.withLock { $0 }
        if files.isEmpty { return [] }
        let recording = try Self.recording()
        let paths = recording.answers.filter { $0.imports && files.contains($0.file) }
            .flatMap { $0.answer["accounts_created"]?.items ?? [] }
        return recording.created.filter { account in account["path"].map(paths.contains) ?? false }
    }

    /// The file, its date order, its columns and the choices; nil for the first look at a file.
    private static func parts(
        of request: APIRequest
    ) throws -> (Data, String, [String: String]?, JSONValue?) {
        guard request.method == "POST", case .data(let body, let type) = request.body else {
            throw SyntheticRefusal.unanswered(request)
        }
        if type.hasPrefix("multipart/form-data") {
            let (file, choices) = try quicken(body, type)
            // Not a plain `nil`: for a JSON value that is `null`.
            let first: JSONValue? = Optional.none
            return (file, "mdy", nil, choices == ["investments": [:]] ? first : choices)
        }
        var members = try Coding.decoder.decode([String: JSONValue].self, from: body)
        let content = members.removeValue(forKey: "content")?.string ?? ""
        let order = members.removeValue(forKey: "date_format")?.string ?? ""
        let columns = members.removeValue(forKey: "column_map")?.members?
            .compactMapValues(\.string)
        return (Data(content.utf8), order, columns, members.isEmpty ? nil : .object(members))
    }

    private static func quicken(_ body: Data, _ type: String) throws -> (Data, JSONValue) {
        let mark = Data("\r\n--\(type.split(separator: "boundary=").last ?? "")".utf8)
        let gap = Data("\r\n\r\n".utf8)
        guard let start = body.range(of: gap),
            let end = body.range(of: mark, in: start.upperBound..<body.endIndex),
            let second = body.range(of: gap, in: end.upperBound..<body.endIndex),
            let last = body.range(of: mark, in: second.upperBound..<body.endIndex)
        else { throw SyntheticRefusal(status: 422, sentence: "The upload has no file.") }
        return (
            Data(body[start.upperBound..<end.lowerBound]),
            try Coding.decoder.decode(
                JSONValue.self, from: Data(body[second.upperBound..<last.lowerBound]))
        )
    }
}

extension SyntheticBackend {
    func answerImport(losesAnswers: Bool = false) {
        let imports = SyntheticImport(losesAnswers: losesAnswers)
        for kind in ["csv", "qif", "quicken"] {
            answer("/import/\(kind)/preview") { try imports.answer($0, imports: false) }
            answer("/import/\(kind)") { try imports.answer($0, imports: true) }
        }
        guard let accounts = handler(of: "/accounts") else { return }
        answer("/accounts") { request in
            let answer = try accounts(request)
            guard request.method == "GET", case let created = try imports.created(),
                !created.isEmpty, let list = try answer.decode(JSONValue.self).items
            else { return answer }
            return try .synthetic(.array(list + created))
        }
    }
}
