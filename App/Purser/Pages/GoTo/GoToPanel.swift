import AppKit
import PurserKit

/// Go To…: a field and one list over the window. Arrows move, Return opens, ⌘Return opens in a new
/// tab, Escape closes and the window has the keyboard as before.
final class GoToPanel: NSPanel {
    private let list: GoToList

    init(model: GoToModel, open: @escaping (_ route: Route, _ inTab: Bool) -> Void) {
        list = GoToList(model: model)
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: GoToList.width, height: 120),
            styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: true)
        title = "Go To"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            standardWindowButton(button)?.isHidden = true
        }
        isReleasedWhenClosed = false
        isRestorable = false
        isMovable = false
        hidesOnDeactivate = false
        collectionBehavior = [.fullScreenAuxiliary, .transient]
        animationBehavior = .none
        contentViewController = list
        list.onClose = { [weak self] in self?.close() }
        list.onOpen = { [weak self] place, inTab in
            self?.close()
            open(place.route, inTab)
        }
        list.onHeight = { [weak self] in self?.fit($0) }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Near the top of the window, as wide as it always is.
    func show(over window: NSWindow) {
        list.start()
        let content = window.contentLayoutRect
        let top = window.convertPoint(toScreen: NSPoint(x: content.midX, y: content.maxY - 48))
        setFrameTopLeftPoint(NSPoint(x: top.x - frame.width / 2, y: top.y))
        window.addChildWindow(self, ordered: .above)
        // A window that is not on the screen, as in a test, brings nothing onto it.
        if window.isVisible { makeKeyAndOrderFront(nil) }
        makeFirstResponder(list.field)
    }

    private func fit(_ height: CGFloat) {
        let top = frame.maxY
        var frame = frameRect(
            forContentRect: NSRect(x: 0, y: 0, width: GoToList.width, height: height))
        frame.size.width = GoToList.width
        frame.origin = NSPoint(x: self.frame.minX, y: top - frame.height)
        setFrame(frame, display: true)
    }

    override func resignKey() {
        super.resignKey()
        close()
    }

    override func close() {
        guard let parent else { return super.close() }
        parent.removeChildWindow(self)
        super.close()
        if NSApp.isActive, parent.isVisible { parent.makeKey() }
    }

    // Before the menu bar, where ⌘Return is another command's.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let keys = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if keys == .command, event.charactersIgnoringModifiers == "\r" {
            list.open(inTab: true)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// The field and what it finds.
final class GoToList: NSViewController {
    static let width: CGFloat = 520
    private static let rowHeight: CGFloat = 28
    private static let mostRows = 12

    var onOpen: (GoToPlace, _ inTab: Bool) -> Void = { _, _ in }
    var onClose: () -> Void = {}
    var onHeight: (CGFloat) -> Void = { _ in }

    let model: GoToModel
    let field = NSTextField()
    let table = NSTableView()
    private let scroll = NSScrollView()
    private let edge = NSBox()
    private var shown: [GoToPlace] = []
    private var following: Task<Void, Never>?
    /// The table changes its selection because the model did.
    private var isShowing = false

    init(model: GoToModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    deinit { following?.cancel() }

    override func loadView() {
        field.placeholderString = "Account, page, holding or payee"
        field.font = .systemFont(ofSize: 18)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        field.setAccessibilityLabel("Go to")
        field.setAccessibilityIdentifier("goTo.field")
        edge.boxType = .separator

        let column = NSTableColumn(identifier: .init("place"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .inset
        table.rowHeight = Self.rowHeight
        table.intercellSpacing = .zero
        table.allowsEmptySelection = true
        // The keyboard stays in the field.
        table.refusesFirstResponder = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        table.setAccessibilityLabel("Places")
        table.setAccessibilityIdentifier("goTo.places")
        scroll.documentView = table
        scroll.drawsBackground = false
        table.backgroundColor = .clear
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.keepScrollBarsFromTab()

        let view = NSView()
        for part in [field, edge, scroll] as [NSView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
        }
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: Self.width),
            field.topAnchor.constraint(equalTo: view.topAnchor, constant: 13),
            field.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
            field.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -18),
            edge.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 11),
            edge.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            edge.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: edge.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        self.view = view
    }

    func start() {
        loadViewIfNeeded()
        model.start()
        show()
        following = Task { [weak self, model] in
            struct Seen: Equatable, Sendable {
                let places: [GoToPlace]
                let chosen: GoToPlace.ID?
            }
            for await _ in Observations({ Seen(places: model.places, chosen: model.chosen) }) {
                self?.show()
            }
        }
    }

    private func show() {
        isShowing = true
        defer { isShowing = false }
        if shown != model.places {
            shown = model.places
            table.reloadData()
            let rows = CGFloat(min(shown.count, Self.mostRows))
            edge.isHidden = shown.isEmpty
            // The field's own part, and the list with the space around its rows.
            let field = 24 + self.field.intrinsicContentSize.height
            onHeight(field + (shown.isEmpty ? 0 : rows * Self.rowHeight + 21))
        }
        let place = shown.firstIndex { $0.id == model.chosen }
        table.selectRowIndexes(place.map { [$0] } ?? [], byExtendingSelection: false)
        if let place { table.scrollRowToVisible(place) }
    }

    func open(inTab: Bool) {
        if let place = model.chosenPlace { onOpen(place, inTab) }
    }

    @objc private func clicked() {
        guard shown.indices.contains(table.clickedRow) else { return }
        model.choose(shown[table.clickedRow].id)
        open(inTab: false)
    }

    private func move(_ step: Int) {
        model.move(step)
        show()
        // VoiceOver is in the field; it is told what the arrows chose.
        guard let place = model.chosenPlace else { return }
        NSAccessibility.post(
            element: view.window ?? field, notification: .announcementRequested,
            userInfo: [
                .announcement: place.spoken,
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ])
    }
}

extension GoToList: NSTextFieldDelegate {
    func controlTextDidChange(_ notification: Notification) { model.text = field.stringValue }

    func control(
        _ control: NSControl, textView: NSTextView, doCommandBy command: Selector
    ) -> Bool {
        switch command {
        case #selector(NSResponder.moveDown): move(1)
        case #selector(NSResponder.moveUp): move(-1)
        case #selector(NSResponder.scrollPageDown), #selector(NSResponder.pageDown):
            move(Self.mostRows)
        case #selector(NSResponder.scrollPageUp), #selector(NSResponder.pageUp):
            move(-Self.mostRows)
        case #selector(NSResponder.insertNewline): open(inTab: false)
        case #selector(NSResponder.cancelOperation): onClose()
        // There is nowhere else to go in here.
        case #selector(NSResponder.insertTab), #selector(NSResponder.insertBacktab): break
        default: return false
        }
        return true
    }
}

extension GoToList: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { shown.count }

    func tableView(
        _ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int
    ) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("place")
        let cell =
            tableView.makeView(withIdentifier: id, owner: nil) as? GoToCell ?? GoToCell()
        cell.identifier = id
        cell.show(shown[row])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        // A click chooses before it opens; what the model chose is chosen already.
        guard !isShowing else { return }
        if shown.indices.contains(table.selectedRow) { model.choose(shown[table.selectedRow].id) }
    }
}

private final class GoToCell: NSTableCellView {
    private let name = NSTextField(labelWithString: "")
    private let kind = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // The keyboard stays in the field, so the chosen row is always the grey one.
        kind.textColor = .readableQuiet
        kind.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        textField = name
        for part in [name, kind] {
            part.translatesAutoresizingMaskIntoConstraints = false
            addSubview(part)
            part.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            name.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            kind.leadingAnchor.constraint(
                greaterThanOrEqualTo: name.trailingAnchor, constant: 12),
            kind.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    func show(_ place: GoToPlace) {
        name.stringValue = place.name
        kind.stringValue =
            place.kind == .search
            ? "" : [place.detail, place.kind.title].compactMap(\.self).joined(separator: " · ")
        setAccessibilityLabel(place.spoken)
        // One stop for VoiceOver, which reads the name with its kind.
        name.setAccessibilityElement(false)
        kind.setAccessibilityElement(false)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }
}
