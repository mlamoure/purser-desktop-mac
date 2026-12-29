import AppKit

/// A line of the table with its row, nil while the row is not read yet.
final class RowNode<Row: Identifiable>: TableNode {
    var row: Row?
    /// Its child lines, once asked for.
    var lines: [RowNode<Row>]?
}

/// The one table every page uses: flat, or an outline when rows have children. It behaves as the
/// Finder's list view does (DESIGN.md §6, §9).
///
/// A page gives it every row (`setRows`) or a page at a time (`setPage`, answering `onNeedRows`).
/// Row IDs are unique in the whole table, child rows included.
///
///     let table = TableController(name: "register.\(account.id)", columns: columns, children: nil)
///     table.onNeedRows = { range in read(offset: range.lowerBound, limit: range.count) }
///
/// A short list among other things on a page is `fitted`: as tall as its rows (`fittedHeight`), so
/// that the page scrolls and not the table, and without the status line.
@MainActor
final class TableController<Row: Identifiable & Sendable>: NSViewController {
    typealias Node = RowNode<Row>

    // MARK: What the page supplies

    /// Asks for rows that came into view: a range of top-level places. The page answers with
    /// `setPage`, or with `rowsNotRead` when the read failed. At most `readsAtOnce` are open.
    var onNeedRows: ((Range<Int>) -> Void)? { didSet { askForRows() } }
    /// The selection as `selection` gives it, after the person or `select` changed it.
    var onSelect: (([Row]) -> Void)?
    /// The person selected other rows or opened a row's fields; not when `select` did.
    var onChoose: (() -> Void)?
    /// A column's ID and whether it sorts up. When set, the page puts the rows in order; when nil,
    /// the table sorts, as it only can with every row loaded.
    var onSort: ((String, Bool) -> Void)?
    /// Return or a double click on a row without `editors`.
    var onOpen: ((Row) -> Void)?
    /// Space. The page shows its preview with `showPreview`.
    var onPreview: ((Row) -> Void)?
    /// The menu for a right-click and for ⋯, for the rows it acts on.
    var rowMenu: (([Row]) -> NSMenu?)? { didSet { showMoreColumn() } }
    /// The words that typing jumps to.
    var typeSelect: ((Row) -> String)?
    /// The sentence VoiceOver reads for a row.
    var spoken: ((Row) -> String)?
    /// The fields for a row that can be edited in place, or nil.
    var editors: ((Row) -> RowEditors?)?
    /// What follows the count and the selection in the status line, such as the selection's total.
    /// Call `refreshStatus` when it changes by itself.
    var statusText: (([Row]) -> String)? { didSet { refreshStatus() } }
    /// Rows that head a group: bold, with their subtotal in its column, never part of the selection.
    var isGroup: ((Row) -> Bool)?
    /// The row that adds up the others: bold, last in any order, and not counted in the status line.
    /// It is selected and opened as they are.
    var isTotal: ((Row) -> Bool)?
    /// What one row and several are called in the status line.
    var rowWords = (one: "row", many: "rows") { didSet { refreshStatus() } }
    /// How many there are, for a page whose table also has rows that are none, such as totals.
    var countedRows: Int? { didSet { if countedRows != oldValue { refreshStatus() } } }
    /// The words for a failed save.
    var errorWords: (any Error) -> String = { $0.localizedDescription }
    /// The name of the CSV file that dragged rows become.
    var exportName: String
    /// The file of rows that are taken out of the table, as Export… writes them. A page that sets it
    /// has Share… for its rows.
    var offerRows: ((TakenRows<Row>) -> RowsOffer?)?
    /// 1, or 2 to show each cell's `secondary` text under its first.
    var linesPerRow = 1 { didSet { if linesPerRow != oldValue { changeRowHeight() } } }

    // MARK: State

    let name: String
    let columns: [TableColumn<Row>]
    let columnsByID: [String: TableColumn<Row>]
    let childRows: ((Row) -> [Row]?)?
    let defaults: UserDefaults
    let reducesMotion: () -> Bool

    let table: any NSTableView & TableHosting
    var outline: NSOutlineView? { table as? NSOutlineView }
    let bridge = TableBridge()
    let isFitted: Bool
    let scrollView: NSScrollView
    let statusLine = TableStatusLine()
    let emptyView = TableEmptyView()
    var headerMenu: TableMenu?
    /// The page's sets of columns, for the Columns menu.
    var columnSetItems: () -> [NSMenuItem] = { [] }

    /// The rows as `setRows` gave them, for sorting them again.
    var given: [Row] = []
    var rows = TableRows<Row>() { didSet { keptSelection = nil } }
    /// The top-level lines the system view has asked for so far.
    var made: [Node?] = []
    var known: [Row.ID: Node] = [:]
    /// The open rows, each as the IDs from its top-level row down.
    var openPaths: Set<[Row.ID]> = []
    var sort: TableSort?
    /// Reads the page has not answered yet.
    var asked: [Range<Int>] = []

    /// The table itself is changing the view: what the view reports now is not the person's doing.
    var isApplying = false
    /// Selected rows that are on no line now, because another order's pages are not read yet.
    var aside: [[Row.ID]: Row] = [:] { didSet { keptSelection = nil } }
    /// The person selected the whole list, part of which is not read: every row but these.
    var everyRowExcept: Set<Row.ID>?
    var lastSelected = IndexSet()
    /// The selected rows and the lines they are on. The status line, the page and each command of
    /// a menu ask for them after one Select All, and 50,000 rows take a while to go through.
    var keptSelection: (lines: IndexSet, rows: [Row])?
    /// Counts the times `selection` was gathered: what is made of it holds until this changes.
    var selectionsFound = 0
    var draggedRows: DraggedRows<Row>?
    /// Rows to select, or to scroll to, when their page arrives.
    var awaited = TableAwaited()

    var session: EditSession<Row>?
    /// When fields were last saved, in the time since the Mac started.
    var lastSave: TimeInterval = -.infinity
    /// The list as it is now, when it moved while a row was being edited.
    var heldRows: TableRows<Row>?
    /// The place of the edited row, when only it changed.
    var heldValues = IndexSet()

    var glowing: [Row.ID: ContinuousClock.Instant] = [:]
    let glowTime: Duration
    var lastTyped: ContinuousClock.Instant?
    var preview: NSPopover?
    let scrollWatch = ScrollWatch()
    var emptyMessage: String?
    var didFitColumns = false
    /// The columns that fit their figures no more: the person gave them a width.
    var chosenWidths: Set<String> = []
    /// The width the columns of a fitted table were last fitted to.
    private var fittedWidth: CGFloat = 0
    private var shownSize = NSSize.zero

    /// Rows per read, the server's largest page.
    static var pageSize: Int { 200 }
    static var readsAtOnce: Int { 2 }

    /// It remembers its columns in `defaults`. A page gives its session's, `session.preferences`,
    /// which for a made-up household are not the person's. `glowTime` and `reducesMotion` are for
    /// tests.
    init(
        name: String, columns: [TableColumn<Row>], children: ((Row) -> [Row]?)? = nil,
        fitted: Bool = false, defaults: UserDefaults = .standard, glowTime: Duration = .seconds(4),
        reducesMotion: @escaping () -> Bool = {
            NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }
    ) {
        self.name = name
        self.columns = columns
        childRows = children
        self.defaults = defaults
        self.glowTime = glowTime
        self.reducesMotion = reducesMotion
        isFitted = fitted
        scrollView = fitted ? FittedScrollView() : NSScrollView()
        exportName = name
        columnsByID = Dictionary(uniqueKeysWithValues: columns.map { ($0.id, $0) })
        table = children == nil ? KitTableView() : KitOutlineView()
        super.init(nibName: nil, bundle: nil)
        setUpTable()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    // MARK: Views

    override func loadView() {
        let view = NSView()
        scrollView.documentView = table
        if isFitted { return fill(view) }
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.keepScrollBarsFromTab()
        emptyView.isHidden = true
        for part in [scrollView, statusLine, emptyView] as [NSView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
        }
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: statusLine.topAnchor),
            statusLine.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            statusLine.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            statusLine.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            emptyView.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyView.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
            emptyView.widthAnchor.constraint(
                lessThanOrEqualTo: scrollView.widthAnchor, constant: -40),
        ])
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            bridge, selector: #selector(TableBridge.scrolled),
            name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        scrollView.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            bridge, selector: #selector(TableBridge.resized),
            name: NSView.frameDidChangeNotification, object: scrollView.contentView)
        // An old mouse wheel says only the second.
        for name in [
            NSScrollView.willStartLiveScrollNotification, NSScrollView.didLiveScrollNotification,
        ] {
            NotificationCenter.default.addObserver(
                bridge, selector: #selector(TableBridge.personScrolled), name: name,
                object: scrollView)
        }
        self.view = view
        refreshStatus()
    }

    private func fill(_ view: NSView) {
        scrollView.drawsBackground = false
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.verticalScrollElasticity = .none
        scrollView.horizontalScrollElasticity = .none
        scrollView.frame = view.bounds
        scrollView.autoresizingMask = [.width, .height]
        view.addSubview(scrollView)
        self.view = view
    }

    /// The height at which a fitted table shows every row.
    var fittedHeight: CGFloat {
        let header = table.headerView?.frame.height ?? 0
        guard rows.count > 0 else { return header }
        return header + table.rect(ofRow: table.numberOfRows - 1).maxY
    }

    /// Scrolls the page a fitted table is on, whose own view has nothing to scroll.
    func reveal(row: Int) {
        guard isFitted, row >= 0 else { return }
        scrollView.scrollToVisible(scrollView.convert(table.rect(ofRow: row), from: table))
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let width = scrollView.contentSize.width
        // A fitted table is as wide as its place on the page, which changes with the window.
        if width > 0, !didFitColumns || (isFitted && width != fittedWidth) {
            didFitColumns = true
            fittedWidth = width
            // The columns of words share the room the others leave.
            isApplying = true
            table.sizeToFit()
            isApplying = false
        }
        askForRows()
        // A smaller window still shows the row that is edited.
        if scrollView.contentSize != shownSize {
            shownSize = scrollView.contentSize
            if let session, let node = node(at: session.path), let row = tableRow(of: node) {
                table.scrollRowToVisible(row)
            }
        }
    }

    private func setUpTable() {
        bridge.host = self
        if let flat = table as? KitTableView { flat.host = self }
        if let outline = table as? KitOutlineView { outline.host = self }
        table.style = .fullWidth
        table.usesAlternatingRowBackgroundColors = !isFitted
        if isFitted { table.backgroundColor = .clear }
        table.allowsMultipleSelection = true
        table.allowsColumnReordering = true
        table.allowsColumnResizing = true
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.rowHeight = lineHeight
        table.setAccessibilityIdentifier(name)
        table.target = bridge
        table.doubleAction = #selector(TableBridge.doubleClicked)
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        makeColumns()
        table.dataSource = nil
        if let outline {
            outline.autoresizesOutlineColumn = false
            outline.dataSource = bridge
            outline.delegate = bridge
        } else {
            table.dataSource = bridge
            table.delegate = bridge
        }
        headerMenu = TableMenu(.columns, of: table)
        table.headerView?.menu = headerMenu?.menu
    }

    var lineHeight: CGFloat { linesPerRow > 1 ? 38 : 24 }

    private func changeRowHeight() {
        applying {
            let anchor = scrollAnchor()
            table.rowHeight = lineHeight
            table.reloadData()
            reopen()
            table.selectRowIndexes(lastSelected, byExtendingSelection: false)
            scroll(to: anchor)
        }
        // Drawing the rows anew took the keyboard from an open field.
        if session != nil { focusEditor(at: nil) }
        askForRows()
    }

    /// Runs a change of the table's own, whose reports are not the person's.
    func applying(_ change: () -> Void) {
        let was = isApplying
        isApplying = true
        change()
        isApplying = was
    }

    // MARK: Foot and empty state

    /// Says why the table is empty, for as long as it is, with one thing to do about it, and a
    /// link to where else it can be helped.
    func show(
        empty: String, button: (String, () -> Void)? = nil, link: (String, () -> Void)? = nil
    ) {
        emptyMessage = empty
        emptyView.show(empty, button: button, link: link)
        refreshStatus()
    }

    /// Writes the status line again, when what `statusText` answers changed.
    func refreshStatus() {
        guard isViewLoaded else { return }
        emptyView.isHidden = rows.count > 0 || emptyMessage == nil
        let count = rowCount
        var parts = ["\(count.formatted()) \(count == 1 ? rowWords.one : rowWords.many)"]
        let selected = selectedCount
        if selected > 0 { parts.append("\(selected.formatted()) selected") }
        if let more = statusText?(selection), !more.isEmpty { parts.append(more) }
        statusLine.text = parts.joined(separator: " · ")
    }

    /// The rows without the groups' headings. In a grouped outline the rows are the groups' lines.
    var rowCount: Int {
        if let countedRows { return countedRows }
        guard let isGroup else {
            guard let isTotal else { return rows.listed }
            return rows.listed - rows.loaded.count(where: isTotal)
        }
        // A group can hold groups, as Investments holds Brokerage and Retirement.
        func count(_ rows: [Row]) -> Int {
            rows.reduce(0) { $0 + (isGroup($1) ? count(childRows?($1) ?? []) : 1) }
        }
        return count(rows.loaded)
    }

    // MARK: Preview

    /// Shows `content` in a popover on the row; Space, Escape or a click elsewhere closes it.
    func showPreview(_ content: NSViewController, for id: Row.ID) {
        guard let node = node(id), let row = tableRow(of: node) else { return }
        preview?.close()
        table.scrollRowToVisible(row)
        let popover = NSPopover()
        popover.behavior = .transient
        // A popover starts at the size its content has, and one that changes size once it is open no
        // longer points at its row.
        let size = content.view.fittingSize
        if size.width > 0, size.height > 0 { content.view.setFrameSize(size) }
        popover.contentViewController = content
        if size.width > 0, size.height > 0 { popover.contentSize = size }
        popover.show(relativeTo: table.rect(ofRow: row), of: table, preferredEdge: .maxY)
        preview = popover
    }
}

/// Rows named by a restored state, or by `select`, that no page has brought yet. IDs are kept as
/// text, which is all a saved state holds.
struct TableAwaited {
    var selected: Set<String> = []
    /// The whole list, however long it is.
    var everyRow = false
    var open: Set<String> = []
    /// Scroll to this row as `select` does.
    var reveal: String?
    /// Put this row where it was: its ID, its place, and its distance from the top edge.
    var scroll: (id: String, place: Int, offset: CGFloat)?

    var isEmpty: Bool {
        selected.isEmpty && !everyRow && open.isEmpty && reveal == nil && scroll == nil
    }
}
