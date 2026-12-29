import AppKit
import PurserKit
import UniformTypeIdentifiers

/// Prints and exports what a window shows. It holds the paper that Page Setup and Print share, and
/// does one report at a time: it is read and laid out away from the main thread, with a line at the
/// foot of the window that says how far it is and can cancel it.
@MainActor final class ReportDesk {
    /// The window's own paper, direction, margins and scale.
    private(set) lazy var printInfo: NSPrintInfo = {
        let info = NSPrintInfo.shared.copy() as? NSPrintInfo ?? NSPrintInfo()
        // Half an inch: a register is wide.
        (info.topMargin, info.bottomMargin) = (36, 36)
        (info.leftMargin, info.rightMargin) = (36, 36)
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        return info
    }()

    let line = ReportProgressLine()
    private var work: Task<Void, Never>?
    /// The view and the choices of the panel that is open.
    private var printing: Printing?

    /// Asks where the file goes. Another one stands in for the save panel in tests.
    var askForFile: (ReportOffer, NSWindow) async -> (URL, table: Int)? = {
        await ReportDesk.savePanel($0, $1)
    }
    /// Has the last word on an operation before it runs.
    var prepare: (NSPrintOperation) -> Void = { _ in }

    /// Opens the system's choices for a file to share, which goes when sharing ends. Another one
    /// stands in for them in tests.
    var showChoices: (URL, ShareRequest) -> Void = { SharePicker($0).show($1) }

    /// It is free for the next report.
    var onEnd: () -> Void = {}

    /// Whether a report is read, laid out, printed or written now.
    var isBusy: Bool { work != nil }

    init() { line.onCancel = { [weak self] in self?.cancel() } }

    isolated deinit { work?.cancel() }

    /// Stops what is being read or written. A file that is not written yet is never begun.
    func cancel() { work?.cancel() }

    // MARK: Page Setup

    func setUpPage(in window: NSWindow) {
        // The panel changes the paper it is given only when the person clicks OK.
        NSPageLayout().beginSheet(using: printInfo, on: window) { _ in }
    }

    // MARK: Print

    func print(_ offer: ReportOffer, session: AppSession, in window: NSWindow) {
        start(in: window, failed: "Could not print \(offer.name).") { [weak self] in
            guard let self else { return }
            line.begin("Reading \(offer.counted)…")
            var report = try await offer.read(progress(offer.counted, session.values))
            report.printed = "Printed \(session.values.time(.now))"
            line.begin("Laying out the pages…")
            let choices = ReportChoices(showsMemos: offer.showsMemos ?? false)
            let layout = try await Self.layOut(
                report, ReportPalette(), first: ReportView.paper(printInfo, choices))
            line.end()
            try Task.checkCancellation()
            await run(layout, choices, name: offer.name, in: window)
        }
    }

    /// Measures every cell and fills the pages, so that the print panel finds them made.
    @concurrent private static func layOut(
        _ report: Report, _ palette: ReportPalette, first paper: ReportLayout.Paper
    ) async throws -> ReportLayout {
        let layout = try ReportLayout(report, palette: palette)
        try Task.checkCancellation()
        _ = layout.pages(on: paper)
        return layout
    }

    private func run(
        _ layout: ReportLayout, _ choices: ReportChoices, name: String, in window: NSWindow
    ) async {
        let view = ReportView(layout, choices: choices)
        let operation = NSPrintOperation(view: view, printInfo: printInfo)
        // The name that Save as PDF offers.
        operation.jobTitle = ReportFile.name(name)
        operation.canSpawnSeparateThread = true
        let panel = operation.printPanel
        panel.options.formUnion([
            .showsCopies, .showsPageRange, .showsPaperSize, .showsOrientation, .showsScaling,
            .showsPreview,
        ])
        panel.addAccessoryController(
            ReportAccessory(
                choices, hasSelection: layout.report.hasSelection,
                hasMemos: layout.report.hasMemos
            ) { [view] in view.choose($0) })
        prepare(operation)
        await withCheckedContinuation { done in
            let printing = Printing { done.resume() }
            self.printing = printing
            operation.runModal(
                for: window, delegate: printing,
                didRun: #selector(Printing.didRun(_:success:contextInfo:)), contextInfo: nil)
        }
        printing = nil
        keep(operation.printInfo)
    }

    /// The paper chosen in the print panel is the window's from now on. The printer, the pages and
    /// the copies are of one print only.
    private func keep(_ info: NSPrintInfo) {
        printInfo.orientation = info.orientation
        printInfo.paperSize = info.paperSize
        printInfo.scalingFactor = info.scalingFactor
    }

    /// Is told on the operation's own thread that it is over.
    private final class Printing: NSObject, Sendable {
        private let done: @Sendable () -> Void
        init(done: @escaping @Sendable () -> Void) { self.done = done }

        @objc nonisolated func didRun(
            _ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?
        ) { done() }
    }

    // MARK: Export

    func export(_ offer: ReportOffer, session: AppSession, in window: NSWindow) {
        start(in: window, failed: "Could not export \(offer.name).") { [weak self] in
            guard let self, let (file, table) = await askForFile(offer, window) else {
                return
            }
            line.begin("Reading \(offer.counted)…")
            let report = try await offer.read(progress(offer.counted, session.values))
            // The page may have been read again while the panel was open.
            guard report.tables.indices.contains(table),
                offer.tables.isEmpty || report.tables.compactMap(\.title) == offer.tables
            else { throw Changed() }
            line.begin("Writing the file…")
            try await ReportFile.write(
                report.tables[table], showsMemos: offer.showsMemos ?? false, to: file)
        }
    }

    private static func savePanel(
        _ offer: ReportOffer, _ window: NSWindow
    ) async -> (URL, table: Int)? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = ReportFile.name(offer.name)
        panel.isExtensionHidden = false
        panel.canCreateDirectories = true
        let picker = offer.tables.count > 1 ? ReportTablePicker(offer.tables) : nil
        panel.accessoryView = picker
        guard await panel.beginSheetModal(for: window) == .OK, let file = panel.url else {
            return nil
        }
        return (file, max(0, picker?.choice.indexOfSelectedItem ?? 0))
    }

    private struct Changed: LocalizedError {
        var errorDescription: String? {
            "The tables on the page changed in the meantime. Try again."
        }
    }

    // MARK: One at a time

    func progress(_ counted: String, _ values: Values) -> ReportOffer.Progress {
        { [weak line] step in
            guard step.total > 0 else { return }
            func count(_ number: Int) -> String {
                number.formatted(.number.locale(values.locale))
            }
            line?.show(
                "Reading \(count(step.done)) of \(count(step.total)) \(counted)…",
                part: Float(step.done) / Float(step.total))
        }
    }

    func start(
        in window: NSWindow, failed: String, _ body: @escaping @MainActor () async throws -> Void
    ) {
        guard work == nil else { return }
        work = Task { [weak self, weak window] in
            var problem: (any Error)?
            do { try await body() } catch { problem = error }
            // What was cancelled is no failure, however the read says it.
            let isCancelled = Task.isCancelled || problem is CancellationError
            self?.line.end()
            self?.work = nil
            self?.onEnd()
            if let problem, !isCancelled, let window {
                Alerts.show(problem, title: failed, in: window)
            }
        }
    }
}
