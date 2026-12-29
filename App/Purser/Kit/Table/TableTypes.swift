import AppKit

/// What a column holds, which decides its alignment, its first sort order and its default width.
enum ColumnKind: Sendable {
    case text
    case date
    /// Right-aligned, in tabular figures.
    case amount
    /// A narrow, centred sign. Its header shows no title; the title is its help tag.
    case mark
    /// The page's own view fills the cell.
    case custom
}

/// One column of a table, with how a row's cell in it reads.
struct TableColumn<Row> {
    let id: String
    let title: String
    let kind: ColumnKind
    let sortable: Bool
    /// Hidden until the person shows it.
    let hidden: Bool
    let cell: (Row) -> CellContent

    /// The width before the person changes it; by its kind when nil.
    var width: CGFloat?
    /// The narrowest it gets, in a small window too; by its kind when nil.
    var leastWidth: CGFloat?
    /// Grows the column to its widest figure, until the person gives it a width of their own.
    var fit: ColumnFit<Row>?
    /// The first click on the header sorts this way. Dates and amounts start with the largest.
    var sortsUpFirst: Bool
    /// How the table compares two rows when it sorts them itself. By default an amount's
    /// `copyText` is read as a decimal string, a date's as an ISO day, and words are compared as
    /// the Finder does.
    var order: ((Row, Row) -> ComparisonResult)?
    /// False for a sign that leads somewhere in this app, which paper and a file have no use for.
    var isPrinted = true
    /// Makes the sign of a `mark` column a button.
    var onClick: ((Row) -> Void)?

    init(
        _ id: String, _ title: String, kind: ColumnKind = .text, sortable: Bool = false,
        hidden: Bool = false, cell: @escaping (Row) -> CellContent
    ) {
        self.id = id
        self.title = title
        self.kind = kind
        self.sortable = sortable
        self.hidden = hidden
        self.cell = cell
        sortsUpFirst = kind != .date && kind != .amount
    }
}

/// How a column finds the width its figures need.
struct ColumnFit<Row> {
    /// It grows no wider than this by itself.
    let most: CGFloat
    /// Of the figures of these rows, those that can be the widest. Making the words of every row
    /// would show in a fast scroll.
    let widest: ([Row]) -> [String]
}

/// What one cell shows.
struct CellContent {
    var text: String
    /// Quieter words after the text, or under it in a table with two lines per row.
    var secondary: String?
    /// The system's label colour when nil. A selected row shows its own colour instead.
    var color: NSColor?
    /// The page's own view, in place of the text.
    var view: NSView?
    /// What Copy and the CSV hold, when that is not `text`.
    var copyText: String?
    /// The sign of a `mark` column.
    var image: NSImage?
    /// The cell's help tag, and what VoiceOver calls a sign.
    var help: String?
    /// A small quiet symbol before the words of a `text` column.
    var symbol: NSImage?
    /// The text has a line through it: an amount that counts for nothing.
    var isStruck = false

    init(
        _ text: String = "", secondary: String? = nil, color: NSColor? = nil, view: NSView? = nil,
        copyText: String? = nil, image: NSImage? = nil, help: String? = nil
    ) {
        self.text = text
        self.secondary = secondary
        self.color = color
        self.view = view
        self.copyText = copyText
        self.image = image
        self.help = help
    }

    var copied: String { copyText ?? text }
}

/// The page's fields for one row being edited, by column, and how to save them.
struct RowEditors {
    var cells: [String: NSView]
    /// The column whose field Tab starts at, wherever the column stands. Nil for the leftmost.
    var first: String?
    /// A field under the others, such as a memo. It is as high as it wants to be; a view whose
    /// fields stand under the columns is a `ColumnAligned`.
    var secondLine: NSView?
    /// Throws when nothing was saved; the fields then stay open and the row says why.
    var save: () async throws -> Void
}

/// A second line that is laid out by the table's columns, the whole row wide: the lines of a split,
/// each field under the column it belongs to.
@MainActor protocol ColumnAligned: NSView {
    /// The shown columns in the view's own coordinates, by ID, after each change of theirs.
    func align(to columns: [String: ClosedRange<CGFloat>])
}

/// The column a table is sorted by.
struct TableSort: Codable, Equatable, Sendable {
    var column: String
    var ascending: Bool
}
