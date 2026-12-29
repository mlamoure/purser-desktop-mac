import AppKit
import PurserKit

/// The pages, then the accounts in their groups with live balances.
final class SidebarController: NSViewController {
    /// The person chose a row.
    var onSelect: (Route) -> Void = { _ in }
    var onOpen: (Route, _ inTab: Bool) -> Void = { _, _ in }
    /// Something its window saves is another now.
    var onChange: () -> Void = {}
    /// What else the menu of an account's row offers.
    var options: (_ account: String) -> [NSMenuItem] = { _ in [] }

    private(set) var folded: Set<String> = []
    /// Where a restored window's list goes once the accounts are in it.
    private var start: CGFloat?
    /// The selected row was last brought into view, and the person has not scrolled since.
    private var followsSelection = false
    private var insets: NSKeyValueObservation?
    private let session: AppSession
    private let outline = SidebarOutline()
    private var model: SidebarModel
    private var route = Route.overview
    /// The outline view knows its rows by object, so a row that stays keeps its own.
    private var items: [SidebarRow.ID: Item] = [:]
    private var roots: [Item] = []
    private var isUpdating = false
    private var following: Task<Void, Never>?

    /// Said to the status line, whose view is not in this one.
    var onModel: (SidebarModel) -> Void = { _ in }

    private final class Item {
        var row: SidebarRow
        var children: [Item] = []
        init(_ row: SidebarRow) { self.row = row }
    }

    init(session: AppSession) {
        self.session = session
        model = SidebarModel(session)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    isolated deinit { following?.cancel() }

    override func loadView() {
        let column = NSTableColumn(identifier: .init("sidebar"))
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.style = .sourceList
        outline.rowSizeStyle = .default
        outline.floatsGroupRows = false
        outline.autoresizesOutlineColumn = false
        outline.dataSource = self
        outline.delegate = self
        outline.setAccessibilityLabel("Sidebar")
        outline.setAccessibilityIdentifier("sidebar")
        let menu = NSMenu()
        menu.delegate = self
        outline.menu = menu
        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.keepScrollBarsFromTab()
        scroll.drawsBackground = false
        view = scroll
        let center = NotificationCenter.default
        center.addObserver(
            self, selector: #selector(willScroll),
            name: NSScrollView.willStartLiveScrollNotification,
            object: scroll)
        // An old mouse wheel says only this.
        center.addObserver(
            self, selector: #selector(willScroll), name: NSScrollView.didLiveScrollNotification,
            object: scroll)
        center.addObserver(
            self, selector: #selector(didScroll), name: NSScrollView.didEndLiveScrollNotification,
            object: scroll)
        scroll.contentView.postsFrameChangedNotifications = true
        center.addObserver(
            self, selector: #selector(roomChanged), name: NSView.frameDidChangeNotification,
            object: scroll.contentView)
        outline.postsFrameChangedNotifications = true
        center.addObserver(
            self, selector: #selector(listChanged), name: NSView.frameDidChangeNotification,
            object: outline)
        // The lines at the foot come after the rows, and lie over the last of them.
        insets = scroll.observe(\.contentInsets) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.view.needsLayout = true }
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        rebuild()
        onModel(model)
        following = Task { [weak self, session] in
            for await model in Observations({ SidebarModel(session) }) {
                guard let self else { return }
                show(model)
            }
        }
    }

    /// Selects the row of the page in front without going anywhere.
    func select(_ route: Route) {
        self.route = route.sidebarRoute
        guard isViewLoaded else { return }
        isUpdating = true
        defer { isUpdating = false }
        let row = (0..<outline.numberOfRows).first { self.row(at: $0)?.route == self.route }
        guard let row else { return outline.deselectAll(nil) }
        if outline.selectedRow != row {
            outline.selectRowIndexes([row], byExtendingSelection: false)
            outline.scrollRowToVisible(row)
            // A restored window's list has a place of its own.
            followsSelection = start == nil
        }
    }

    func restore(folded groups: Set<String>, top: CGFloat?) {
        folded = groups
        start = top
        guard isViewLoaded else { return }
        unfold()
        select(route)
        view.needsLayout = true
    }

    // MARK: Its place

    private var scroll: NSScrollView? { viewIfLoaded as? NSScrollView }

    /// How far down it is, to save: a window can close before the list has been there.
    var top: CGFloat? {
        start ?? scroll.map { $0.contentView.bounds.minY + $0.contentInsets.top }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        outline.sizeLastColumnToFit()
        goBack()
        if start == nil, followsSelection, outline.selectedRow >= 0 {
            outline.scrollRowToVisible(outline.selectedRow)
        }
    }

    /// A scroller that takes room comes and goes with the folds, and the list does not always
    /// follow by itself.
    @objc private func roomChanged() { view.needsLayout = true }

    /// Tried again while the list grows, because its last rows and the foot under it come later.
    /// Whatever the person does in the list ends it.
    private func goBack() {
        guard let start, let scroll, roots.contains(where: { !$0.children.isEmpty }),
            scroll.contentView.bounds.height > 0
        else { return }
        let clip = scroll.contentView
        let place = NSRect(
            origin: NSPoint(x: clip.bounds.minX, y: start - scroll.contentInsets.top),
            size: clip.bounds.size)
        let nearest = clip.constrainBoundsRect(place).origin
        clip.scroll(to: nearest)
        scroll.reflectScrolledClipView(clip)
        if abs(nearest.y - place.minY) < 1 { self.start = nil }
    }

    /// Not at once: the rows are still being put in, and the selected one is shown after that.
    @objc private func listChanged() {
        if start != nil { view.needsLayout = true }
    }
    @objc private func willScroll() {
        start = nil
        followsSelection = false
    }
    @objc private func didScroll() { onChange() }

    func focus() { view.window?.makeFirstResponder(outline) }

    // MARK: Drawing

    private func show(_ new: SidebarModel) {
        let old = model
        if new == old { return }
        model = new
        onModel(new)
        func shape(_ rows: [SidebarRow]) -> [[SidebarRow.ID]] {
            rows.map { [$0.id] + $0.children.map(\.id) }
        }
        if shape(old.rows) != shape(new.rows) { return rebuild() }
        // Only figures and names changed: the rows, the scroll position and the focus stay.
        for row in new.rows.flatMap({ [$0] + $0.children }) { items[row.id]?.row = row }
        for index in 0..<outline.numberOfRows {
            let cell = outline.view(atColumn: 0, row: index, makeIfNecessary: false)
            if let row = row(at: index) { (cell as? SidebarCell)?.show(row, values: new.values) }
        }
    }

    private func rebuild() {
        let old = items
        items = [:]
        func keep(_ row: SidebarRow) -> Item {
            let item = old[row.id] ?? Item(row)
            item.row = row
            item.children = row.children.map(keep)
            items[row.id] = item
            return item
        }
        roots = model.rows.map(keep)
        isUpdating = true
        outline.reloadData()
        isUpdating = false
        unfold()
        select(route)
        if start != nil { view.needsLayout = true }
    }

    private func unfold() {
        isUpdating = true
        defer { isUpdating = false }
        for item in roots where !item.children.isEmpty {
            guard case .group(let id) = item.row.id else { continue }
            if folded.contains(id) { outline.collapseItem(item) } else { outline.expandItem(item) }
        }
    }

    private func row(at index: Int) -> SidebarRow? { (outline.item(atRow: index) as? Item)?.row }
}

extension SidebarController: NSOutlineViewDataSource, NSOutlineViewDelegate {
    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? Item)?.children.count ?? roots.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        (item as? Item)?.children[index] ?? roots[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? Item)?.children.isEmpty == false
    }

    func outlineView(
        _ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any
    ) -> NSView? {
        guard let row = (item as? Item)?.row else { return nil }
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell = outlineView.makeView(withIdentifier: id, owner: nil) as? SidebarCell
        let view = cell ?? SidebarCell()
        view.identifier = id
        view.show(row, values: model.values)
        return view
    }

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        (item as? Item)?.row.route != nil
    }

    func outlineView(
        _ outlineView: NSOutlineView, typeSelectStringFor tableColumn: NSTableColumn?, item: Any
    ) -> String? {
        (item as? Item)?.row.title
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !isUpdating, let chosen = row(at: outline.selectedRow)?.route, chosen != route
        else { return }
        start = nil
        followsSelection = true
        route = chosen
        onSelect(chosen)
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        foldChanged(notification, true)
    }

    func outlineViewItemDidExpand(_ notification: Notification) {
        foldChanged(notification, false)
    }

    private func foldChanged(_ notification: Notification, _ isFolded: Bool) {
        guard !isUpdating, let item = notification.userInfo?["NSObject"] as? Item,
            case .group(let id) = item.row.id
        else { return }
        start = nil
        if isFolded { folded.insert(id) } else { folded.remove(id) }
        onChange()
        // The page's row may have come into view, or left it.
        select(route)
    }
}

extension SidebarController: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let route = row(at: outline.clickedRow)?.route else { return }
        for (title, inTab) in [("Open in New Tab", true), ("Open in New Window", false)] {
            let item = NSMenuItem(title: title, action: #selector(open), keyEquivalent: "")
            item.target = self
            item.tag = inTab ? 1 : 0
            item.representedObject = route
            menu.addItem(item)
        }
        let more = route.account.map(options) ?? []
        if !more.isEmpty { menu.addItem(.separator()) }
        more.forEach(menu.addItem)
    }

    @objc private func open(_ item: NSMenuItem) {
        if let route = item.representedObject as? Route { onOpen(route, item.tag == 1) }
    }
}

private final class SidebarOutline: NSOutlineView {
    // A click on the row of the page in front changes nothing, so it only takes the keyboard.
    override var acceptsFirstResponder: Bool { true }
}

/// The quiet lines at the sidebar's foot: whether the app is live, when the banks last synced, and
/// whether the server is an inert copy.
final class SidebarFoot: NSSplitViewItemAccessoryViewController {
    private let live = SidebarFoot.line("sidebar.live")
    private let banks = SidebarFoot.line("sidebar.banks")
    private let inert = SidebarFoot.styled(WrappingLine(""), "sidebar.inert")
    private var model: SidebarModel?
    private var clock: Timer?

    override func loadView() {
        let stack = NSStackView(views: [live, banks, inert])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 16, bottom: 8, right: 12)
        view = stack
        inert.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -28).isActive = true
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        draw()
        // "14 minutes ago" goes on by itself.
        let clock = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.draw() }
        }
        clock.tolerance = 15
        RunLoop.main.add(clock, forMode: .common)
        self.clock = clock
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        clock?.invalidate()
        clock = nil
    }

    func show(_ model: SidebarModel) {
        self.model = model
        if isViewLoaded { draw() }
    }

    private func draw() {
        for (line, words) in [
            (live, model?.live), (banks, model.flatMap { $0.bankSync.words($0.values, now: .now) }),
            (inert, model?.isInert == true ? AppSession.inertWords : nil),
        ] {
            line.stringValue = words ?? ""
            line.toolTip = words
            line.isHidden = words == nil
        }
    }

    private static func line(_ id: String) -> NSTextField {
        let line = styled(SidebarLabel(labelWithString: ""), id)
        line.lineBreakMode = .byTruncatingTail
        return line
    }

    private static func styled(_ line: NSTextField, _ id: String) -> NSTextField {
        line.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        line.textColor = .readableQuiet
        line.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        line.setAccessibilityIdentifier(id)
        return line
    }
}
