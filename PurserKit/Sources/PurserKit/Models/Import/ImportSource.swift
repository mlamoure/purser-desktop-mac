import Foundation

public enum ImportKind: String, Sendable {
    case qif, csv, quicken
}

/// The file as it was when it was chosen, or the pasted text. It is read once and kept in memory:
/// every preview and the import itself send these bytes, whatever becomes of the file meanwhile.
public struct ImportSource: Hashable, Sendable {
    enum Content: Hashable, Sendable {
        case text(String)
        case quicken(Data)
    }

    public let kind: ImportKind
    public let name: String
    /// In bytes.
    public let size: Int
    let content: Content

    /// Reads a file, or the data file in a `.quicken` package.
    public static func read(_ url: URL) throws -> ImportSource {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        let file = try dataFile(at: url)
        let before = try attributes(of: file)
        guard before.isRegularFile == true else {
            throw ImportFileError("Choose a regular data file.")
        }
        let bytes: Data
        do {
            // Not mapped: a mapped file changes with the file.
            bytes = try Data(contentsOf: file)  // local file
        } catch {
            throw ImportFileError(reading: error)
        }
        let after = try attributes(of: file)
        guard bytes.count == before.fileSize, after.fileSize == before.fileSize,
            after.contentModificationDate == before.contentModificationDate
        else {
            throw ImportFileError(
                "The file changed while being read. Close the other application and try again.")
        }
        return try ImportSource(name: url.lastPathComponent, bytes: bytes)
    }

    init(name: String, bytes: Data) throws {
        self.name = name
        size = bytes.count
        if bytes.starts(with: Self.sqliteHeader) {
            kind = .quicken
            content = .quicken(bytes)
            return
        }
        if bytes.contains(0) {
            throw ImportFileError(
                "This is not a Quicken for Mac data file, a QIF file or a CSV file.")
        }
        // As a browser reads it, so that the same file is the same rows from the web app and here.
        var text = String(decoding: bytes, as: UTF8.self)
        if text.unicodeScalars.first == "\u{FEFF}" { text.unicodeScalars.removeFirst() }
        guard !text.allSatisfy(\.isWhitespace) else { throw ImportFileError("The file is empty.") }
        switch (name as NSString).pathExtension.lowercased() {
        case "qif": kind = .qif
        case "csv": kind = .csv
        default: kind = Self.kind(of: text)
        }
        content = .text(text)
    }

    public init(pasted text: String) {
        kind = Self.kind(of: text)
        name = kind == .qif ? "Pasted QIF" : "Pasted CSV"
        size = text.utf8.count
        content = .text(text)
    }

    /// QIF starts with a `!` line; a comma in the first line is CSV.
    static func kind(of text: String) -> ImportKind {
        let text = text.drop(while: \.isWhitespace)
        if text.first == "!" { return .qif }
        return text.prefix { !$0.isNewline }.contains(",") ? .csv : .qif
    }

    private static let sqliteHeader = Data("SQLite format 3\0".utf8)

    /// A Quicken file is a package, and its rows are in the file `data` in it.
    private static func dataFile(at url: URL) throws -> URL {
        guard try attributes(of: url).isDirectory == true else { return url }
        let data = url.appending(path: "data", directoryHint: .notDirectory)
        guard url.pathExtension.lowercased() == "quicken",
            FileManager.default.fileExists(atPath: data.path(percentEncoded: false))
        else {
            throw ImportFileError(
                "Choose a file, or a Quicken for Mac file, whose name ends in .quicken.")
        }
        return data
    }

    private static func attributes(of url: URL) throws -> URLResourceValues {
        var url = url
        url.removeAllCachedResourceValues()
        do {
            return try url.resourceValues(forKeys: [
                .isRegularFileKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey,
            ])
        } catch {
            throw ImportFileError(reading: error)
        }
    }
}

/// Why a file on this Mac cannot be read. Nothing of what is in it is said.
struct ImportFileError: LocalizedError, Equatable {
    let sentence: String

    init(_ sentence: String) { self.sentence = sentence }

    init(reading error: any Error) {
        sentence = "Could not read the file. \(error.localizedDescription)"
    }

    var errorDescription: String? { sentence }
}

/// Everything one count is made of: the file, how it is read, and the choices. The preview and the
/// import are the same body sent to two addresses, so what was counted is what is imported.
struct ImportSubmission: Hashable, Sendable {
    let source: ImportSource
    let dateOrder: String
    let columns: [String: String]?
    /// As sent; nil for the first look at a file.
    let request: ImportRequest?

    /// Counts, and writes nothing.
    func preview() throws -> APIRequest { try call("/preview") }

    /// Writes.
    func commit() throws -> APIRequest { try call("") }

    private func call(_ suffix: String) throws -> APIRequest {
        // As data and not as `.json`, which has a minute: a file may take the server longer.
        APIRequest(
            method: "POST", path: "/import/\(source.kind.rawValue)\(suffix)", body: try body())
    }

    private func body() throws -> APIRequest.Body {
        switch source.content {
        case .text(let text):
            var members = request?.members ?? [:]
            members["content"] = .string(text)
            members["date_format"] = .string(dateOrder)
            if source.kind == .csv, let columns {
                members["column_map"] = .object(columns.mapValues(JSONValue.string))
            }
            return .data(
                try Coding.encoder.encode(JSONValue.object(members)),
                contentType: "application/json")
        case .quicken(let file):
            let request = JSONValue.object(request?.members ?? ["investments": [:]])
            return Self.form(file: file, request: try Coding.encoder.encode(request))
        }
    }

    private static func form(file: Data, request: Data) -> APIRequest.Body {
        let boundary = "purser-\(UUID().uuidString)"
        var body = Data()
        body.reserveCapacity(file.count + request.count + 512)
        func add(_ text: String) { body.append(contentsOf: text.utf8) }
        add("--\(boundary)\r\n")
        add("Content-Disposition: form-data; name=\"file\"; filename=\"data\"\r\n")
        add("Content-Type: application/octet-stream\r\n\r\n")
        body.append(file)
        add("\r\n--\(boundary)\r\n")
        add("Content-Disposition: form-data; name=\"request\"\r\n\r\n")
        body.append(request)
        add("\r\n--\(boundary)--\r\n")
        return .data(body, contentType: "multipart/form-data; boundary=\(boundary)")
    }
}
