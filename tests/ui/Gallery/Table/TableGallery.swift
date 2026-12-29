import AppKit

/// The table kit alone. `GALLERY_TABLE` chooses what it shows: `states` (every state side by side,
/// the default), `register` (rows read a page at a time), `splits`, `groups`, or `bench`.
@MainActor
final class TableGallery: NSViewController {
    /// What the last action was, for a test to read.
    private let said = NSTextField(labelWithString: "Nothing yet")
    private var demos: [TableDemo] = []

    override func loadView() {
        view = NSView()
        installMenu()
        let choice = ProcessInfo.processInfo.environment["GALLERY_TABLE"] ?? "states"
        if choice == "bench" { return embed(TableBenchmark()) }
        said.setAccessibilityIdentifier("gallery.said")
        said.lineBreakMode = .byTruncatingTail
        let say: (String) -> Void = { [said] in said.stringValue = $0 }
        switch choice {
        case "register": demos = [.register(say)]
        case "splits": demos = [.splits(say)]
        case "groups": demos = [.groups(say)]
        default: demos = TableDemo.states(say)
        }
        demos.count == 1 ? showOne(demos[0]) : showGrid()
    }

    private func showOne(_ demo: TableDemo) {
        let buttons = NSStackView(
            views: demo.actions.map { title, act in GalleryButton(title, act) } + [said])
        let stack = NSStackView(views: [buttons, demo.table.view])
        stack.orientation = .vertical
        stack.alignment = .leading
        addChild(demo.table)
        demo.table.view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        keep(demo.table.view, width: 560, height: 280)
        fill(with: stack, margin: 8)
    }

    private func showGrid() {
        let cells = demos.map { demo -> NSView in
            addChild(demo.table)
            let title = NSTextField(labelWithString: demo.title)
            title.font = .boldSystemFont(ofSize: NSFont.smallSystemFontSize)
            let stack = NSStackView(views: [title, demo.table.view])
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 4
            demo.table.view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            keep(demo.table.view, width: 420, height: 130)
            return stack
        }
        let rows = stride(from: 0, to: cells.count, by: 2).map { index -> NSView in
            let row = NSStackView(views: Array(cells[index..<min(index + 2, cells.count)]))
            row.distribution = .fillEqually
            row.alignment = .top
            for cell in row.arrangedSubviews {
                cell.heightAnchor.constraint(equalTo: row.heightAnchor).isActive = true
            }
            return row
        }
        let grid = NSStackView(views: rows)
        grid.orientation = .vertical
        grid.distribution = .fillEqually
        for row in rows { row.widthAnchor.constraint(equalTo: grid.widthAnchor).isActive = true }
        fill(with: grid, margin: 12)
    }

    /// The smallest a table is worth looking at; a page of the app decides this for itself.
    private func keep(_ view: NSView, width: CGFloat, height: CGFloat) {
        view.widthAnchor.constraint(greaterThanOrEqualToConstant: width).isActive = true
        view.heightAnchor.constraint(greaterThanOrEqualToConstant: height).isActive = true
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        for demo in demos { demo.start?(demo.table) }
        if let first = demos.first { view.window?.makeFirstResponder(first.table.table) }
    }

    private func embed(_ child: NSViewController) {
        addChild(child)
        fill(with: child.view, margin: 0)
    }

    private func fill(with content: NSView, margin: CGFloat) {
        content.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: view.topAnchor, constant: margin),
            content.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: margin),
            content.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -margin),
            content.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -margin),
        ])
    }

    /// The menu bar the shell will have: the table answers these by the responder chain alone.
    private func installMenu() {
        // The system makes only the app's own menu, and another gallery may have added Edit.
        guard NSApp.mainMenu?.item(withTitle: "View") == nil else { return }
        let bar = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let item = bar.addItem(withTitle: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            for entry in items { menu.addItem(entry) }
            item.submenu = menu
        }
        func submenu(_ menu: TableMenu) -> NSMenuItem {
            let item = NSMenuItem(title: menu.menu.title, action: nil, keyEquivalent: "")
            item.submenu = menu.menu
            return item
        }
        add(
            "Purser Gallery",
            [
                NSMenuItem(
                    title: "Quit", action: #selector(NSApplication.terminate), keyEquivalent: "q")
            ])
        add(
            "Edit",
            [
                NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"),
                NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"),
                NSMenuItem(
                    title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"
                ),
            ])
        add("View", [submenu(.columns), submenu(.sortBy)])
        NSApp.mainMenu = bar
    }
}

/// A button that runs a closure.
private final class GalleryButton: NSButton {
    private var act: () -> Void = {}

    convenience init(_ title: String, _ act: @escaping () -> Void) {
        self.init(title: title, target: nil, action: nil)
        self.act = act
        target = self
        action = #selector(run)
    }

    @objc private func run() { act() }
}
