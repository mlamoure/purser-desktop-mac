import AppKit

// Rows in: whole lists, pages, and keeping the person's place while they change.

extension TableController {
    /// Every row of the list.
    func setRows(_ new: [Row]) {
        given = new
        asked = []
        fitColumns(to: new)
        let arranged = arrange(new)
        change { rows in
            let isSame = rows.isList(arranged)
            rows.replaceAll(arranged)
            return isSame ? .values(rows.lines) : .structure
        }
    }

    /// The rows from `offset` on, of `total`. When the total changed, or a row came from another
    /// place, the rows that were read before stay until they are read again.
    func setPage(_ new: [Row], at offset: Int, total: Int) {
        given = []
        let page = offset..<(offset + max(new.count, 1))
        asked.removeAll { $0.overlaps(page) }
        fitColumns(to: new)
        change(page: page) { $0.setPage(new, at: offset, total: total) }
        // An empty answer would be asked for again at once, for ever.
        if !new.isEmpty { askForRows() }
    }

    /// The list is another one, or in another order: its length stays until the next page says
    /// otherwise, and no row is known. The page must drop answers that were on their way.
    func forgetRows() {
        given = []
        asked = []
        change(keepsPlace: false) {
            $0.forget()
            return .structure
        }
        askForRows()
    }

    /// The rows are the same ones and say something else now: a name or the day changed. Only what
    /// is on screen is written again, however many rows were read.
    func rewrite() {
        let edited = session?.path.first
        keptSelection = nil
        applying {
            // Lines under a row are rows of their own, made from what it said before.
            for case let node? in made where node.lines != nil && node.row?.id != edited {
                if let row = node.row { update(node, with: row) }
            }
            configureVisible { _ in true }
        }
        refreshStatus()
    }

    /// Changes the rows and shows them. Taking an edited row's line away would take its fields
    /// with it, so while a row is edited a list that moved is kept aside, whole, until the edit
    /// ends; what is on screen and what `rows` says are always the same list. `page` is where the
    /// new rows are when they are a page.
    func change(
        keepsPlace: Bool = true, page: Range<Int>? = nil,
        _ change: (inout TableRows<Row>) -> TableRows<Row>.Change
    ) {
        if session != nil {
            var new = heldRows ?? rows
            let what = change(&new)
            if heldRows == nil, case .values(let range) = what {
                rows = new
                applyValues(range)
            } else {
                heldRows = new
            }
            return
        }
        // Read first: which rows are selected is only known from the list they are selected in.
        let anchor = scrollAnchor()
        let selected = selectedPaths()
        switch change(&rows) {
        case .values(let range):
            // Lines came or went under a row that stays.
            if applyValues(range) {
                applying {
                    restoreSelection(selected)
                    if keepsPlace { scroll(to: anchor) }
                }
                refreshStatus()
            }
        case .structure:
            applyStructure(selected: selected, anchor: keepsPlace ? anchor : nil, page: page)
        }
        // With every row read, the selected lines say it all.
        if everyRowExcept != nil, rows.isComplete {
            everyRowExcept = nil
            refreshStatus()
        }
    }

    /// A read that `onNeedRows` asked for failed. It is asked for again when the table scrolls.
    func rowsNotRead(_ range: Range<Int>) { asked.removeAll { $0.overlaps(range) } }

    func scrolled() {
        if !isApplying { scrollWatch.moved() }
        askForRows()
    }

    func askForRows() {
        // While a moved list waits for an edit to end, the lines on screen are not its places.
        // Nor is where the table stands halfway through a change where the person will be.
        guard let onNeedRows, isViewLoaded, !isApplying, heldRows == nil, !rows.isComplete
        else { return }
        var visible = visibleTopLevel
        if visible.isEmpty { visible = 0..<1 }
        var found = rows.wanted(
            visible, page: Self.pageSize, asked: asked, limit: Self.readsAtOnce - asked.count)
        // A selected stretch needs its rows, to be copied or acted on.
        if found.isEmpty, everyRowExcept == nil, asked.isEmpty,
            let missing = selectedPlaces.first(where: { rows[$0] == nil })
        {
            found = rows.wanted(
                missing..<(missing + 1), page: Self.pageSize, asked: asked, limit: 1)
        }
        asked += found
        for range in found { onNeedRows(range) }
    }

    private var visibleTopLevel: Range<Int> {
        let lines = table.rows(in: table.visibleRect)
        guard lines.length > 0, let first = node(atRow: lines.location),
            let last = node(atRow: lines.location + lines.length - 1)
        else { return 0..<0 }
        return first.root.index..<(last.root.index + 1)
    }

    // MARK: Lines

    func topLine(_ index: Int) -> Node {
        if let node = made[index] { return node }
        let row = rows[index]
        let node: Node
        if let row, let old = known[row.id] {
            node = old
            node.index = index
            update(node, with: row)
        } else {
            node = Node(parent: nil, index: index)
            node.row = row
        }
        made[index] = node
        if let row { known[row.id] = node }
        return node
    }

    func lines(of node: Node) -> [Node] {
        if let lines = node.lines { return lines }
        let lines = makeLines(of: node, reusing: [])
        node.lines = lines
        return lines
    }

    private func makeLines(of node: Node, reusing old: [Node]) -> [Node] {
        guard let row = node.row, let found = childRows?(row) else { return [] }
        let before = Dictionary(
            old.compactMap { line in line.row.map { ($0.id, line) } },
            uniquingKeysWith: { first, _ in first })
        return arrange(found).enumerated().map { index, row in
            let line = before[row.id] ?? Node(parent: node, index: index)
            line.index = index
            update(line, with: row)
            return line
        }
    }

    private func update(_ node: Node, with row: Row) {
        node.row = row
        if let old = node.lines { node.lines = makeLines(of: node, reusing: old) }
    }

    func path(of node: Node) -> [Row.ID]? {
        guard let id = node.row?.id else { return nil }
        guard let parent = node.parent as? Node else { return [id] }
        return path(of: parent).map { $0 + [id] }
    }

    func node(at path: [Row.ID]) -> Node? {
        guard let first = path.first, let index = rows.index(of: first), index < made.count
        else { return nil }
        return path.dropFirst().reduce(topLine(index)) { node, id in
            node.flatMap { lines(of: $0).first { $0.row?.id == id } }
        }
    }

    /// The loaded line of a row at any depth, open or not.
    func node(_ id: Row.ID) -> Node? {
        if let node = node(at: [id]) { return node }
        guard childRows != nil else { return nil }
        func search(_ node: Node) -> Node? {
            if node.row?.id == id { return node }
            for line in lines(of: node) {
                if let found = search(line) { return found }
            }
            return nil
        }
        for index in made.indices {
            if let found = search(topLine(index)) { return found }
        }
        return nil
    }

    /// The line's row in the view; nil inside a closed row.
    func tableRow(of node: Node) -> Int? {
        guard let outline else { return node.index }
        // After a reload the outline makes every line above to find out. With nothing open there is
        // nothing to find out.
        if openPaths.isEmpty, node.parent == nil { return node.index }
        let row = outline.row(forItem: node)
        return row < 0 ? nil : row
    }

    // MARK: Changing the view

    /// Shows the rows in `range` again, which stay where they are. True when there are other lines
    /// under one of them now.
    @discardableResult func applyValues(_ range: Range<Int>) -> Bool {
        var others: [Node] = []
        applying {
            for index in range where made[index] != nil {
                if let node = applyValue(at: index) { others.append(node) }
            }
            reload(others)
            configureVisible { range.contains($0.root.index) }
            arrived(range)
        }
        refreshStatus()
        return !others.isEmpty
    }

    /// The line at a place when there are other lines under it now.
    private func applyValue(at index: Int) -> Node? {
        guard let row = rows[index], let node = made[index] else { return nil }
        if session?.path.first == row.id {
            heldValues.insert(index)
            return nil
        }
        let before = outline == nil ? nil : Branch(of: node, in: self)
        known[row.id] = node
        update(node, with: row)
        // Gathered while the row was edited, the selection still has the row from before.
        keptSelection = nil
        return before == nil || before == Branch(of: node, in: self) ? nil : node
    }

    /// The outline lays itself out after each line it reads again, unless they are one update: a
    /// page of 200 splits would hold up a scroll.
    private func reload(_ nodes: [Node]) {
        guard let outline, !nodes.isEmpty else { return }
        outline.beginUpdates()
        for node in nodes { outline.reloadItem(node, reloadChildren: true) }
        outline.endUpdates()
        for node in nodes { if let id = node.row?.id { reopen(under: id) } }
    }

    /// Which lines are under a line, at every level the view has asked for. Not which row the line
    /// itself is: one that was not read yet and has no lines looks the same to the outline after.
    private struct Branch: Equatable {
        struct Line: Equatable {
            let id: Row.ID?
            let branch: Branch
        }

        let canOpen: Bool
        let lines: [Line]?

        @MainActor init(of node: Node, in table: TableController) {
            canOpen = table.canOpen(node)
            lines = node.lines?.map { Line(id: $0.row?.id, branch: Branch(of: $0, in: table)) }
        }
    }

    /// Shows the list anew, with the selection, the open rows and the place on screen kept by ID.
    private func applyStructure(
        selected: [[Row.ID]: Row], anchor: ScrollAnchor?, page: Range<Int>?
    ) {
        let hasOtherLength = made.count != rows.count
        applying {
            let stays = page.map(giveLinesOtherRows) ?? false
            if !stays {
                made = Array(repeating: nil, count: rows.count)
                // The line of a row that is gone does no harm until there are more of them than rows.
                if known.count > rows.loadedCount {
                    known = known.filter { rows.index(of: $0.key) != nil }
                }
                table.reloadData()
                reopen()
            }
            restoreSelection(selected)
            if let anchor { scroll(to: anchor) } else { scrollToTop() }
            if stays { configureVisible { _ in true } }
            arrived(0..<rows.count)
        }
        // A page asks for the total of a large selection by what is left out of it: a new row is.
        if hasOtherLength, selected.count > 200 { onSelect?(selection) }
        refreshStatus()
    }

    /// After one new row at the top every page that was read comes again with its rows one place
    /// further down, and to reload the table for each of them makes every line on the screen anew,
    /// page after page. So the lines stay, each with the row that is in its place now, and the list
    /// grows or shrinks at its end. Not with rows open, whose lines go where their row goes.
    private func giveLinesOtherRows(on page: Range<Int>) -> Bool {
        let (before, after) = (made.count, rows.count)
        guard openPaths.isEmpty, isGroup == nil, before > 0, after > 0,
            abs(after - before) <= Self.pageSize
        else { return false }
        if after < before {
            for case let node? in made[after...] { forget(node) }
            made.removeLast(before - after)
        } else {
            made += Array(repeating: nil, count: after - before)
        }
        let shift = after - rows.listed
        let lines = (page.lowerBound + shift)..<(page.upperBound + shift)
        var others: [Node] = []
        for index in made.indices {
            guard let node = made[index] else { continue }
            let id = rows.id(at: index)
            guard lines.contains(index) || node.row?.id != id else { continue }
            let was = outline == nil ? nil : Branch(of: node, in: self)
            if node.row?.id != id { forget(node) }
            if let row = rows[index] {
                known[row.id] = node
                update(node, with: row)
            } else {
                (node.row, node.lines) = (nil, nil)
            }
            if was != nil, was != Branch(of: node, in: self) { others.append(node) }
        }
        changeLength(from: before, to: after)
        reload(others)
        return true
    }

    /// The line stands for its row no more. Another one may do so already.
    private func forget(_ node: Node) {
        if let id = node.row?.id, known[id] === node { known[id] = nil }
    }

    private func changeLength(from before: Int, to after: Int) {
        let ends = IndexSet(integersIn: min(before, after)..<max(before, after))
        guard !ends.isEmpty else { return }
        switch (outline, after > before) {
        case (let outline?, true): outline.insertItems(at: ends, inParent: nil, withAnimation: [])
        case (let outline?, false): outline.removeItems(at: ends, inParent: nil, withAnimation: [])
        case (nil, true): table.insertRows(at: ends, withAnimation: [])
        case (nil, false): table.removeRows(at: ends, withAnimation: [])
        }
    }

    /// Opens again what was open, all of it or what is under one top-level row.
    func reopen(under root: Row.ID? = nil) {
        guard let outline else { return }
        let paths = root == nil ? openPaths : openPaths.filter { $0.first == root }
        for path in paths.sorted(by: { $0.count < $1.count }) {
            if let node = node(at: path), !outline.isItemExpanded(node) { outline.expandItem(node) }
        }
    }

    /// Fills the lines on screen again.
    func configureVisible(where matches: (Node) -> Bool) {
        table.enumerateAvailableRowViews { view, row in
            guard let view = view as? TableRowView, let node = node(atRow: row) as? Node,
                matches(node)
            else { return }
            configure(view, for: node)
            // A hidden column's cells too: they are as they were left when it is shown again.
            for (index, column) in table.tableColumns.enumerated() {
                if let cell = view.view(atColumn: index) as? NSView {
                    fill(cell, column: column, node: node)
                }
            }
        }
    }

    // MARK: The place on screen

    struct ScrollAnchor {
        /// The lines on screen, each with its distance from the top edge, in case the first goes.
        var lines: [(path: [Row.ID], offset: CGFloat)]
        var y: CGFloat
    }

    /// The header lies over the rows, and the clip view keeps room for it.
    var topOffset: CGFloat { -scrollView.contentView.contentInsets.top }

    /// The width that rows are seen in. A scroll bar that is always shown lies over the scroll
    /// view's content and is told of as an inset; `contentSize` counts the room under it too.
    var visibleWidth: CGFloat {
        let insets = scrollView.contentView.contentInsets
        return scrollView.contentView.frame.width - insets.left - insets.right
    }

    func scrollAnchor() -> ScrollAnchor {
        let y = scrollView.contentView.bounds.minY
        // At the top the person sees what is new; anywhere else the rows on screen stay.
        guard y > topOffset + 1 else { return ScrollAnchor(lines: [], y: topOffset) }
        let range = table.rows(in: scrollView.contentView.bounds)
        let lines = (range.location..<range.location + range.length).compactMap { row in
            (node(atRow: row) as? Node).flatMap(path).map { ($0, table.rect(ofRow: row).minY - y) }
        }
        return ScrollAnchor(lines: lines, y: y)
    }

    func scroll(to anchor: ScrollAnchor) {
        for line in anchor.lines {
            if let node = node(at: line.path), let row = tableRow(of: node) {
                return scroll(toY: table.rect(ofRow: row).minY - line.offset)
            }
        }
        scroll(toY: anchor.y)
    }

    func scrollToTop() { scroll(toY: topOffset) }

    func scroll(toY y: CGFloat) {
        let clip = scrollView.contentView
        // The view's height follows its rows only when it is laid out.
        table.layoutSubtreeIfNeeded()
        let end = max(topOffset, table.frame.height - clip.bounds.height)
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: min(max(y, topOffset), end)))
        scrollView.reflectScrolledClipView(clip)
    }

    // MARK: Glow

    /// Tints rows that just changed for 4 seconds. The tint fades, except under Reduce Motion.
    func glow(_ ids: Set<Row.ID>) {
        let now = ContinuousClock.now
        for id in ids { glowing[id] = now }
        configureVisible { $0.row.map { ids.contains($0.id) } ?? false }
        Task { [weak self, glowTime] in
            try? await Task.sleep(for: glowTime)
            self?.endGlow(ids)
        }
    }

    /// Rows begin to glow with a change, or stop: what they were before goes from their words too.
    func glow(_ ids: Set<Row.ID>, isLit: Bool) {
        if isLit {
            glow(ids)
        } else {
            configureVisible { $0.row.map { ids.contains($0.id) } ?? false }
        }
    }

    private func endGlow(_ ids: Set<Row.ID>) {
        let now = ContinuousClock.now
        // A row that changed again meanwhile glows on.
        let ended = ids.filter { glowing[$0].map { now - $0 >= glowTime } ?? false }
        for id in ended { glowing[id] = nil }
        configureVisible { $0.row.map { ended.contains($0.id) } ?? false }
    }

    func applyGlow(to view: TableRowView, id: Row.ID?) {
        guard let start = id.flatMap({ glowing[$0] }) else { return view.endGlow() }
        view.glow(
            elapsed: (ContinuousClock.now - start) / .seconds(1), of: glowTime / .seconds(1),
            fades: !reducesMotion())
    }
}
