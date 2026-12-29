import Foundation
import Testing

@testable import PurserKit

@Suite struct ImportSourceTests {
    private func source(_ name: String, _ text: String) throws -> ImportSource {
        try ImportSource(name: name, bytes: Data(text.utf8))
    }

    @Test func aFileIsKnownByItsHeaderThenItsNameThenItsText() throws {
        let sqlite = "SQLite format 3\0"
        #expect(try source("data", sqlite).kind == .quicken)
        #expect(try source("export.csv", sqlite).kind == .quicken)
        #expect(try source("checking.QIF", "Date,Amount").kind == .qif)
        #expect(try source("activity.csv", "!Type:Bank").kind == .csv)
        #expect(try source("download", " !Type:Bank\n").kind == .qif)
        #expect(try source("download", "Date,Payee,Amount\n").kind == .csv)
        #expect(ImportSource(pasted: "!Type:Bank\n").name == "Pasted QIF")
        #expect(ImportSource(pasted: "date,amount\n").name == "Pasted CSV")
    }

    @Test func whatIsNoTextIsRefused() {
        #expect(throws: ImportFileError.self) {
            try ImportSource(name: "binary.csv", bytes: Data([0, 1, 2]))
        }
        #expect(throws: ImportFileError.self) { try ImportSource(name: "a.csv", bytes: Data()) }
        #expect(throws: ImportFileError.self) {
            try ImportSource.read(URL(filePath: "/dev/zero"))
        }
    }

    /// The same bytes must be the same rows from the web app and from here.
    @Test func textIsReadAsABrowserReadsIt() throws {
        let latin =
            Data([0xEF, 0xBB, 0xBF]) + Data("a,b\r\nCaf".utf8) + Data([0xE9]) + Data("\n".utf8)
        let source = try ImportSource(name: "a.csv", bytes: latin)
        #expect(source.content == .text("a,b\r\nCaf\u{FFFD}\n"))
        #expect(source.size == latin.count)
    }

    @Test func aQuickenPackageIsItsDataFile() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let package = folder.appending(path: "Household.quicken")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        #expect(throws: ImportFileError.self) { try ImportSource.read(package) }
        try Data("SQLite format 3\0rows".utf8).write(to: package.appending(path: "data"))
        let source = try ImportSource.read(package)
        #expect(source.kind == .quicken)
        #expect(source.name == "Household.quicken")
        #expect(throws: ImportFileError.self) { try ImportSource.read(folder) }
    }

    @Test func aPreviewAndItsImportSendTheSame() throws {
        var request = ImportRequest(["later": "kept"])
        request.send("A", to: .leaveOut)
        let submission = ImportSubmission(
            source: try source("a.csv", "a,b"), dateOrder: "dmy", columns: ["date": "When"],
            request: request)
        let (preview, commit) = (try submission.preview(), try submission.commit())
        #expect(preview.path == "/import/csv/preview")
        #expect(commit.path == "/import/csv")
        #expect(commit.method == "POST")
        #expect(preview.body == commit.body)
        guard case .data(let body, let type) = commit.body else {
            Issue.record("no body")
            return
        }
        #expect(type == "application/json")
        #expect(
            try Coding.decoder.decode(JSONValue.self, from: body) == [
                "content": "a,b", "date_format": "dmy", "column_map": ["date": "When"],
                "later": "kept", "account_map": ["A": nil],
            ])
    }

    @Test func sizesReadAsInAFileBrowser() {
        #expect(ImportWords.size(18 * 1024) == "18 KB")
        #expect(ImportWords.size(67_318_579) == "64.2 MB")
        #expect(ImportWords.size(52_428_800) == "50 MB")
        #expect(ImportWords.size(900) == "900 B")
    }
}
