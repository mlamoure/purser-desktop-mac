import AppKit

/// One table of the gallery with the page it would have around it.
@MainActor
struct TableDemo {
    let title: String
    let table: TableController<SampleRow>
    /// Buttons for what happens without the person, such as a change from the server.
    var actions: [(String, () -> Void)] = []
    var start: ((TableController<SampleRow>) -> Void)?

    typealias Say = (String) -> Void

    /// Preferences of the gallery's own, empty at every start unless a test asks to keep them.
    private static let defaults: UserDefaults = {
        let name = "io.github.mlamoure.Purser.Gallery.tables"
        let defaults = UserDefaults(suiteName: name)!
        if ProcessInfo.processInfo.environment["GALLERY_KEEP"] == nil {
            defaults.removePersistentDomain(forName: name)
        }
        return defaults
    }()

    private static func table(
        _ name: String, _ columns: [TableColumn<SampleRow>], outline: Bool = false,
        glow: Duration = .seconds(4), _ say: @escaping Say
    ) -> TableController<SampleRow> {
        let table = TableController(
            name: name, columns: columns, children: outline ? { $0.lines } : nil,
            defaults: defaults, glowTime: glow)
        table.exportName = "Harbor Checking"
        table.table.setAccessibilityLabel("Sample")
        table.rowWords = ("transaction", "transactions")
        table.spoken = SampleColumns.spoken
        table.typeSelect = \.payee
        table.onOpen = { say("Opened \($0.id)") }
        table.onSelect = { rows in
            say("Selected \(rows.prefix(4).map(\.id).joined(separator: " "))")
        }
        table.rowMenu = { rows in
            say("Menu for \(rows.prefix(4).map(\.id).joined(separator: " "))")
            let menu = NSMenu()
            for title in ["Edit", "Mark as Cleared", "Show History"] {
                menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
            }
            return menu
        }
        table.onPreview = { [weak table] row in
            let label = NSTextField(labelWithString: "Preview of \(row.payee)")
            label.setAccessibilityIdentifier("gallery.preview")
            let content = NSViewController()
            content.view = NSStackView(views: [label])
            (content.view as? NSStackView)?.edgeInsets = .init(
                top: 16, left: 16, bottom: 16, right: 16)
            table?.showPreview(content, for: row.id)
        }
        table.statusText = { rows in
            rows.isEmpty ? "" : SampleRow.shown(rows.reduce(0) { $0 + $1.cents })
        }
        return table
    }

    /// The register, read a page at a time and sorted by a server that takes a moment. Short unless
    /// `GALLERY_ROWS` says otherwise: UI automation reads every row's element for each question it
    /// asks, so in a long list each step of a test takes seconds. `bench.py` measures 50,000 rows.
    static func register(_ say: @escaping Say) -> TableDemo {
        let rows = ProcessInfo.processInfo.environment["GALLERY_ROWS"].flatMap(Int.init) ?? 40
        let server = SampleServer(count: rows)
        weak var shown: TableController<SampleRow>?
        let table = table(
            "gallery.register",
            SampleColumns.register { row in
                say("Cleared \(row.id)")
                server.change(row.id) { $0.isCleared.toggle() }
                shown?.setPage(
                    server.page(server.place(row.id), 1), at: server.place(row.id),
                    total: server.count)
            }, say)
        shown = table
        table.editors = { row in SampleEditors.make(for: row, server: server, table: shown, say) }
        table.onSort = { column, ascending in
            say("Sort \(column) \(ascending ? "up" : "down")")
            server.sort(column, ascending)
        }
        table.onNeedRows = { range in
            let generation = server.generation
            Task {
                try? await Task.sleep(for: .milliseconds(60))
                guard generation == server.generation else { return }
                shown?.setPage(
                    server.page(range.lowerBound, range.count), at: range.lowerBound,
                    total: server.count)
            }
        }
        return TableDemo(
            title: "Register", table: table,
            actions: [
                (
                    "Change Row",
                    {
                        // What an agent's change to the third row looks like.
                        server.change("t2") { $0.payee = "Changed by the server" }
                        shown?.setPage(server.page(0, 200), at: 0, total: server.count)
                        shown?.glow(["t2"])
                    }
                ),
                (
                    "Add Row",
                    {
                        server.addFirst()
                        shown?.setPage(server.page(0, 200), at: 0, total: server.count)
                    }
                ),
                ("Two Lines", { shown.map { $0.linesPerRow = 3 - $0.linesPerRow } }),
            ],
            start: { $0.setPage(server.page(0, 50), at: 0, total: server.count) })
    }

    static func splits(_ say: @escaping Say) -> TableDemo {
        let table = table("gallery.splits", SampleColumns.register(), outline: true, say)
        return TableDemo(
            title: "Splits", table: table,
            start: { $0.setRows((0..<40).map { SampleRow($0, splits: true) }) })
    }

    static func groups(_ say: @escaping Say) -> TableDemo {
        let table = table("gallery.groups", SampleColumns.accounts, outline: true, say)
        table.isGroup = \.heads
        table.rowWords = ("account", "accounts")
        table.statusText = nil
        return TableDemo(
            title: "Groups with a subtotal", table: table,
            start: {
                $0.setRows(SampleRow.accounts)
                for index in 0..<3 { $0.outline?.expandItem($0.topLine(index)) }
            })
    }

    /// Every state at once, for the captures.
    static func states(_ say: @escaping Say) -> [TableDemo] {
        let few = (0..<12).map { SampleRow($0) }
        let plain = table(
            "states.plain", SampleColumns.register { _ in }, glow: .seconds(86_400), say)
        let two = table("states.two", SampleColumns.register(), say)
        two.linesPerRow = 2
        let editing = table("states.editing", SampleColumns.register(), say)
        editing.editors = { row in
            SampleEditors.make(for: row, server: nil, table: nil, say)
        }
        let waiting = table("states.waiting", SampleColumns.register(), say)
        let empty = table("states.empty", SampleColumns.register(), say)
        return [
            TableDemo(
                title: "Selected and just changed", table: plain,
                start: {
                    $0.setRows(few)
                    $0.select("t2", scroll: false)
                    $0.glow(["t4"])
                }),
            TableDemo(title: "Two lines per row", table: two, start: { $0.setRows(few) }),
            TableDemo(
                title: "Edited in the row, refused by the server", table: editing,
                start: { table in
                    table.setRows(few)
                    table.beginEditing("t1")
                    table.saveEdit()
                }),
            TableDemo(
                title: "Split lines", table: Self.splits(say).table,
                start: {
                    $0.setRows((0..<12).map { SampleRow($0, splits: true) })
                    $0.select("t3.1", scroll: false)
                }),
            groups(say),
            TableDemo(
                title: "Rows on their way", table: waiting,
                start: { $0.setPage(Array(few.prefix(2)), at: 0, total: 40) }),
            TableDemo(
                title: "Empty", table: empty,
                start: {
                    $0.setRows([])
                    $0.show(empty: "No transactions match.", button: ("Clear Filters", {}))
                }),
        ]
    }
}

/// The fields of an edited row, as a page would supply them.
@MainActor
enum SampleEditors {
    struct Refused: LocalizedError { let errorDescription: String? }

    static func make(
        for row: SampleRow, server: SampleServer?, table: TableController<SampleRow>?,
        _ say: @escaping TableDemo.Say
    ) -> RowEditors {
        func field(_ id: String, _ text: String) -> NSTextField {
            let field = NSTextField(string: text)
            field.setAccessibilityIdentifier("edit.\(id)")
            return field
        }
        let payee = field("payee", row.payee)
        let category = field("category", row.category)
        let amount = field("amount", row.amount)
        amount.alignment = .right
        let memo = field("memo", row.memo)
        memo.placeholderString = "Memo"
        memo.setAccessibilityLabel("Memo")
        return RowEditors(
            cells: ["payee": payee, "category": category, "amount": amount], secondLine: memo
        ) {
            try await Task.sleep(for: .milliseconds(server == nil ? 0 : 150))
            // A payee "refuse" is this server's closed period.
            guard let server, payee.stringValue != "refuse" else {
                throw Refused(errorDescription: "The date is in a closed period.")
            }
            server.change(row.id) {
                $0.payee = payee.stringValue
                $0.memo = memo.stringValue
            }
            say("Saved \(row.id)")
            let place = server.place(row.id)
            table?.setPage(server.page(place, 1), at: place, total: server.count)
        }
    }
}

/// A server's side of a register: it holds the rows, sorts and pages them.
@MainActor
final class SampleServer {
    private var rows: [SampleRow]
    private(set) var generation = 0

    init(count: Int) { rows = (0..<count).map { SampleRow($0) } }

    var count: Int { rows.count }

    func page(_ offset: Int, _ limit: Int) -> [SampleRow] {
        Array(rows[min(offset, rows.count)..<min(offset + limit, rows.count)])
    }

    func place(_ id: String) -> Int { rows.firstIndex { $0.id == id } ?? 0 }

    func change(_ id: String, _ change: (inout SampleRow) -> Void) { change(&rows[place(id)]) }

    func addFirst() {
        rows.insert(SampleRow(id: "new\(rows.count)", payee: "Just added", cents: -500), at: 0)
    }

    func sort(_ column: String, _ ascending: Bool) {
        generation += 1
        rows.sort { a, b in
            let (first, second) = ascending ? (a, b) : (b, a)
            return switch column {
            case "amount": (first.cents, a.number) < (second.cents, b.number)
            case "payee": (first.payee, a.number) < (second.payee, b.number)
            case "category": (first.category, a.number) < (second.category, b.number)
            default: first.number > second.number
            }
        }
    }
}
