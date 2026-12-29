import AppKit
import PurserKit
import SwiftUI
import UniformTypeIdentifiers

/// The audit log: a table of its entries, newest first, and under it all about the selected one.
///
/// Not a `PaneTable`: several entries can be selected and copied, older ones come as it scrolls, and
/// it shares its room with the details.
final class AuditLogController: NSViewController, CommandHandling {
    private let session: AppSession
    let model: AuditModel
    let table: TableController<AuditEntry>
    /// The entry the detail area is about: the one selected row.
    private let detail = PaneSelection<AuditEntry>()
    private var following: Task<Void, Never>?
    private var scrolling: (any NSObjectProtocol)?
    /// The filter before View Related Activity, to go back to when its token is taken away.
    private var before: AuditFilter?

    init(session: AppSession) {
        self.session = session
        model = AuditModel(session: session)
        table = TableController(
            name: "audit", columns: AuditColumns(session, model).all, defaults: session.preferences)
        super.init(nibName: nil, bundle: nil)
        setUpTable()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    isolated deinit {
        following?.cancel()
        scrolling.map(NotificationCenter.default.removeObserver)
    }

    // MARK: Views

    override func loadView() {
        let view = NSView()
        self.view = view
        let header = NSHostingView(
            rootView: AuditHeader(
                model: model, remove: { [weak self] in self?.remove($0) },
                export: { [weak self] in self?.export() }
            )
            .environment(\.values, session.values))
        header.sizingOptions = [.intrinsicContentSize]
        header.setAccessibilityLabel("Audit Log View and Filter")
        // The table gets the room, not the space around the header.
        header.setContentHuggingPriority(.required, for: .vertical)
        let details = NSHostingController(
            rootView: AuditDetailView(
                selection: detail, model: model,
                showRelated: { [weak self] in self?.showRelated(to: $0) }
            )
            .environment(\.values, session.values))
        details.sizingOptions = []
        details.view.setAccessibilityLabel("Entry Details")
        let split = NSSplitViewController()
        split.splitView.isVertical = false
        split.splitView.dividerStyle = .thin
        let list = NSSplitViewItem(viewController: table)
        list.minimumThickness = 150
        let below = NSSplitViewItem(viewController: details)
        // Enough to read without scrolling at once; the divider gives it more.
        below.minimumThickness = 200
        // The table takes the room that is left.
        below.holdingPriority = .init(260)
        split.addSplitViewItem(list)
        split.addSplitViewItem(below)
        addChild(split)
        for part in [header, split.view] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.topAnchor),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            split.view.topAnchor.constraint(equalTo: header.bottomAnchor),
            split.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            split.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            split.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        model.start()
        following = Task { [weak self, model] in
            struct Seen: Equatable, Sendable {
                let entries: [AuditEntry]
                let isRead: Bool
                let problem: ErrorWords?
                let options: AuditOptions?
                let names: [String: String]
                let hasMore: Bool
            }
            let changes = Observations {
                Seen(
                    entries: model.entries, isRead: model.isRead, problem: model.problem,
                    options: model.options, names: model.accountNames, hasMore: model.hasMore)
            }
            for await _ in changes { self?.show() }
        }
        scrolling = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: table.scrollView.contentView,
            queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.readMoreNearTheEnd() } }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        takeKeyboard(table.table)
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        following?.cancel()
        scrolling.map(NotificationCenter.default.removeObserver)
        scrolling = nil
        model.stop()
    }

    private func setUpTable() {
        table.table.allowsMultipleSelection = true
        table.table.setAccessibilityLabel("Audit entries")
        table.rowWords = (one: "entry", many: "entries")
        table.exportName = "Audit Log"
        table.typeSelect = { [session] in
            AuditLine($0, accountNames: [:], values: session.values).who
        }
        table.spoken = { [session, model] in
            AuditLine($0, accountNames: model.accountNames, values: session.values).spoken
        }
        table.statusText = { [session, model] _ in model.status(session.values) }
        table.onSelect = { [detail] in detail.row = $0.count == 1 ? $0[0] : nil }
        table.rowMenu = { [weak self] in
            guard let entry = $0.first, $0.count == 1 else { return nil }
            return self?.menu(for: entry)
        }
    }

    private func show() {
        if let problem = model.problem, model.entries.isEmpty {
            table.show(
                empty: problem.sentence, button: ("Try Again", { [model] in model.retry() }))
        } else if model.isRead {
            table.show(empty: AuditWords.empty)
        }
        table.setRows(model.entries)
        table.refreshStatus()
        detail.row = table.selection.count == 1 ? table.selection[0] : nil
        readMoreNearTheEnd()
    }

    /// Older entries come by themselves, a screen before the person gets to them.
    private func readMoreNearTheEnd() {
        guard model.hasMore, view.window != nil else { return }
        let visible = table.scrollView.contentView.bounds
        if visible.maxY + visible.height >= table.table.frame.height { model.readMore() }
    }

    // MARK: Related activity

    private func menu(for entry: AuditEntry) -> NSMenu? {
        guard let request = entry.request, request != model.filter.request else { return nil }
        let menu = NSMenu()
        menu.addItem(
            PaneMenuItem("View Related Activity") { [weak self] in self?.showRelated(to: request) })
        return menu
    }

    func showRelated(to request: String) {
        if model.filter.request == nil { before = model.filter }
        model.filter = .related(to: request)
        view.window?.makeFirstResponder(table.table)
    }

    func remove(_ token: AuditFilter.Token) {
        if token == .request, let before {
            model.filter = before
            self.before = nil
        } else {
            model.filter.remove(token)
        }
    }

    // MARK: Export

    func canPerform(_ command: CommandID) -> Bool {
        command == .exportFile && model.isRead && model.problem == nil && !model.isExporting
    }

    func commandStatus(_ command: CommandID) -> CommandStatus? {
        command == .exportFile ? CommandStatus(isRunning: model.isExporting) : nil
    }

    func perform(_ command: CommandID) { if command == .exportFile { export() } }

    private func export() {
        guard canPerform(.exportFile), let window = view.window else { return }
        let formats = AuditExportFormats()
        let panel = Self.exportPanel(formats)
        panel.beginSheetModal(for: window) { [weak self] answer in
            // The panel does not keep its delegate.
            withExtendedLifetime(formats) {}
            self?.finish(panel, answer)
        }
    }

    static func exportPanel(_ formats: (any NSOpenSavePanelDelegate)? = nil) -> NSSavePanel {
        let panel = NSSavePanel()
        panel.delegate = formats
        panel.allowedContentTypes = AuditExportFormat.allCases.map(\.type)
        panel.showsContentTypes = true
        panel.nameFieldStringValue = AuditExportFormat.csv.fileName
        panel.message = AuditWords.exportNote
        return panel
    }

    /// Exports when the person chose a file. Signing out ends the panel as Cancel does.
    func finish(_ panel: NSSavePanel, _ answer: NSApplication.ModalResponse) {
        guard answer == .OK, let file = panel.url else { return }
        export(to: file, as: AuditExportFormat(of: panel.currentContentType))
    }

    func export(to file: URL, as format: AuditExportFormat) {
        Task { [weak self, model] in
            do {
                try AuditModel.write(try await model.export(as: format), to: file)
                AccessibilityNotification.Announcement("Exported").post()
            } catch is CancellationError {
            } catch {
                guard let window = self?.view.window else { return }
                Alerts.show(error, title: "The audit log was not exported.", in: window)
            }
        }
    }
}

extension AuditExportFormat {
    var type: UTType { self == .csv ? .commaSeparatedText : .json }

    init(of type: UTType?) { self = type == .json ? .json : .csv }
}

/// Names the formats in the save panel as the web does.
private final class AuditExportFormats: NSObject, NSOpenSavePanelDelegate {
    func panel(_ sender: Any, displayNameFor type: UTType) -> String? {
        AuditExportFormat(of: type).title
    }
}

/// The columns of the audit log.
@MainActor struct AuditColumns {
    private let session: AppSession
    private let model: AuditModel

    init(_ session: AppSession, _ model: AuditModel) {
        self.session = session
        self.model = model
    }

    private func line(_ entry: AuditEntry) -> AuditLine {
        AuditLine(entry, accountNames: model.accountNames, values: session.values)
    }

    var all: [TableColumn<AuditEntry>] {
        // A column of words, not of dates: the first of those speaks for the row.
        var time = TableColumn<AuditEntry>("time", "Time") {
            CellContent(session.values.time($0.at), copyText: $0.at.formatted(.iso8601))
        }
        time.width = 175
        time.leastWidth = 172
        var who = TableColumn<AuditEntry>("who", "Who") {
            let line = line($0)
            let all = [line.who, line.person, line.whoKind].compactMap(\.self)
            // All three do not fit, and only a sign-in has a person's name.
            return CellContent(
                line.who, secondary: line.person ?? line.whoKind,
                help: all.joined(separator: " · "))
        }
        who.width = 260
        var what = TableColumn<AuditEntry>("what", "What") { CellContent(line($0).what) }
        what.width = 145
        var data = TableColumn<AuditEntry>("data", "Data") {
            let line = line($0)
            return CellContent(line.data, color: .secondaryLabelColor, help: line.data)
        }
        data.width = 135
        var outcome = TableColumn<AuditEntry>("outcome", "Outcome") {
            let line = line($0)
            let marks = line.marks.joined(separator: ", ")
            return CellContent(
                line.outcome, secondary: marks.isEmpty ? nil : marks,
                color: line.tone == .failure
                    ? .readableRed : line.tone == .warning ? .readableOrange : nil,
                help: marks.isEmpty ? nil : marks)
        }
        // An outcome with a privacy mark after it.
        outcome.width = 260
        return [time, who, what, data, outcome]
    }
}
