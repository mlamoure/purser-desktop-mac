import AppKit
import PDFKit
import Synchronization
import Testing

@testable import PurserKit

/// A main window that is never put on the screen, whose prints are saved as PDF and whose save
/// panel answers by itself.
@MainActor final class PrintHarness {
    enum Paper: String, CaseIterable {
        case letter, a4
        var size: NSSize {
            self == .letter
                ? NSSize(width: 612, height: 792) : NSSize(width: 595.2755, height: 841.8898)
        }
    }

    let session: AppSession
    let window: MainWindowController
    let folder: URL
    /// The accessory's choices for the next print.
    var choices: (ReportAccessory) -> Void = { _ in }
    /// The table that the save panel's menu has chosen, and whether the person cancels it.
    var chosenTable = 0
    var cancelsPanel = false
    private(set) var offered: [String] = []
    private(set) var isAccessoryThere = false
    private let windows: MainWindows
    private var number = 0

    init(rows: Int = 50, scene: SyntheticScene? = nil, backend: SyntheticBackend? = nil)
        async throws
    {
        folder = FileManager.default.temporaryDirectory
            .appending(path: "purser-print-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        session = AppSession(
            connect: ConnectFlow(store: MemoryStore(), openURL: { _ in }),
            synthetic: backend ?? SyntheticBackend(rows: rows, scene: scene),
            preferences: MemoryDefaults())
        session.start()
        windows = MainWindows(session: session, start: nil)
        window = MainWindowController(
            session: session, windows: windows, state: WindowState(.overview), start: nil)
        window.window?.setContentSize(NSSize(width: 1200, height: 800))
        window.reports.askForFile = { [weak self] offer, _ in
            guard let self else { return nil }
            offered.append(offer.name)
            return cancelsPanel ? nil : (file(offer.name, "csv"), chosenTable)
        }
        await wait("signed in") {
            session.stage == .signedIn && session.today != nil && session.person != nil
                && session.accounts.count >= 9
        }
    }

    isolated deinit {
        window.window?.close()
        try? FileManager.default.removeItem(at: folder)
    }

    func wait(
        _ what: Comment, within limit: Duration = .seconds(30),
        sourceLocation: SourceLocation = #_sourceLocation, until isTrue: () -> Bool
    ) async {
        #expect(await happens(within: limit, isTrue), what, sourceLocation: sourceLocation)
    }

    func file(_ name: String, _ kind: String) -> URL {
        folder.appending(path: "\(ReportFile.name(name)).\(kind)")
    }

    var files: [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    }

    /// Goes to a page and waits until it can be printed.
    @discardableResult func open<P: Page>(_ route: Route, as type: P.Type = P.self) async throws
        -> P
    {
        window.go(route)
        let page = try #require(window.page as? P)
        window.window?.layoutIfNeeded()
        await wait("there is something to print") { window.canPerform(.printPage) }
        return page
    }

    func account(_ name: String) throws -> String {
        try #require(session.accounts.first { $0.name == name }?.id)
    }

    /// Prints what the window shows with the command of the menu, and reads the PDF.
    func print(_ paper: Paper = .letter, landscape: Bool = false, scale: CGFloat = 1) async throws
        -> PDFDocument
    {
        try #require(window.canPerform(.printPage))
        number += 1
        let file = folder.appending(path: "print \(number).pdf")
        let info = window.reports.printInfo
        info.paperSize = paper.size
        info.orientation = landscape ? .landscape : .portrait
        info.scalingFactor = scale
        isAccessoryThere = false
        window.reports.prepare = { [self] operation in
            operation.showsPrintPanel = false
            operation.showsProgressPanel = false
            operation.printInfo.jobDisposition = .save
            operation.printInfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = file
            for case let accessory as ReportAccessory in operation.printPanel.accessoryControllers {
                isAccessoryThere = true
                _ = accessory.view
                choices(accessory)
            }
        }
        window.perform(.printPage)
        #expect(!window.canPerform(.printPage), "one at a time")
        // 50,000 rows take the system 19 seconds on a Mac that does nothing else.
        await wait("it is printed", within: .seconds(120)) { !window.reports.isBusy }
        return try #require(PDFDocument(url: file))
    }

    /// Exports what the window shows with the command of the menu, and reads the file.
    func export() async throws -> [[String]] {
        window.perform(.exportFile)
        await wait("it is written") { !window.reports.isBusy }
        let data = try Data(contentsOf: file(try #require(offered.last), "csv"))
        return Self.rows(String(decoding: data, as: UTF8.self))
    }

    /// The fields of a CSV file.
    static func rows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var isQuoted = false
        // By scalars: "\r\n" is one character.
        let scalars = Array(text.unicodeScalars.drop { $0 == "\u{FEFF}" })
        var place = 0
        while place < scalars.count {
            let next = scalars[place]
            if isQuoted {
                if next == "\"", place + 1 < scalars.count, scalars[place + 1] == "\"" {
                    field.unicodeScalars.append("\"")
                    place += 1
                } else if next == "\"" {
                    isQuoted = false
                } else {
                    field.unicodeScalars.append(next)
                }
            } else {
                switch next {
                case "\"": isQuoted = true
                case ",":
                    row.append(field)
                    field = ""
                case "\r": break
                case "\n":
                    rows.append(row + [field])
                    (row, field) = ([], "")
                default: field.unicodeScalars.append(next)
                }
            }
            place += 1
        }
        if !field.isEmpty || !row.isEmpty { rows.append(row + [field]) }
        return rows
    }
}

extension PDFDocument {
    func words(_ page: Int) -> String { self.page(at: page)?.string ?? "" }
    var allWords: String { (0..<pageCount).map { words($0) }.joined(separator: "\n") }
}
