import AppKit
import PurserKit

/// What a page puts on paper or in a file: its words and figures as they were when the command was
/// chosen, and every row of its tables. It is made of plain values, so that thousands of rows are
/// measured, drawn and written away from the main thread.
struct Report: Sendable {
    /// A figure above the tables, such as a balance. The server's, as on the page.
    struct Figure: Equatable, Sendable {
        var label: String
        var value: String
        var detail: String?
    }

    /// The page or the account.
    var title: String
    /// The view, the filters and the dates.
    var details: [String]
    var figures: [Figure] = []
    var tables: [ReportTable]
    /// The day it was printed, for the foot of each page.
    var printed = ""

    var hasMemos: Bool { tables.contains { $0.memoColumn != nil } }
    var hasSelection: Bool { tables.contains { $0.lines.contains(where: \.isSelected) } }
}

struct ReportTable: Sendable {
    /// Above its columns, on a page with several tables.
    var title: String?
    var columns: [ReportColumn]
    var lines: [ReportLine]
    /// Under the last row: what the rows come to, and what is not among them.
    var closing: [String] = []
    /// The same when only the selected rows are printed.
    var selectedClosing: [String] = []

    /// The column whose cells have memos: the payee of a register.
    var memoColumn: Int?
}

struct ReportColumn: Equatable, Sendable {
    enum Kind: Sendable {
        /// Breaks into lines where the paper is narrow.
        case words
        /// Dates and signs: as wide as the widest, and never cut.
        case short
        /// The same, at the right.
        case figure
    }

    var id: String
    var title: String
    var kind = Kind.words
    /// Its heading on paper, when that is not `title`.
    var printedTitle: String?
    var heading: String { printedTitle ?? title }
    /// What a file has in columns of their own, after this one. On paper the cell says it itself:
    /// by a line through it, or in its quieter words.
    var parts: [Part] = []

    struct Part: Equatable, Sendable {
        var id: String
        var title: String
        var isFigure = false
    }
}

struct ReportCell: Equatable, Sendable {
    var text = ""
    /// Quieter words after the text, or under it.
    var secondary: String?
    /// Under both, when memos are printed.
    var memo: String?
    var ink = ReportInk.plain
    /// It counts for nothing.
    var isStruck = false
    /// What a file holds, when that is not `text`.
    var copied: String?
    /// `copied` is a figure in a column of words: its minus sign is no formula.
    var isFigure = false
    /// By the ids of the column's parts.
    var parts: [String: String] = [:]

    var isEmpty: Bool { text.isEmpty && (secondary ?? "").isEmpty && (memo ?? "").isEmpty }
}

struct ReportLine: Sendable {
    enum Style: Sendable { case row, heading, total }

    var cells: [ReportCell]
    /// How far it stands under another line.
    var depth = 0
    var style = Style.row
    var isSelected = false
    /// The currency of its amounts. A file names it: it has no symbols.
    var currency: String?
    /// What the line is, for a file whose lines are not all alike: in a file a total stands among
    /// the rows it adds up. Nil in a table where they are.
    var row: String?
    /// A part of the line above, which a file has already: its amount would count twice.
    var isPart = false
}

/// The colours of figures and words, by what they say. What they say is in the text too: a minus
/// sign, or the word itself.
enum ReportInk: CaseIterable, Sendable {
    case plain, quiet, faint, gain, loss, warning

    init(_ color: NSColor?) {
        self =
            switch color {
            case NSColor.secondaryLabelColor: .quiet
            case NSColor.tertiaryLabelColor: .faint
            case NSColor.readableGreen: .gain
            case NSColor.readableRed: .loss
            case NSColor.readableOrange: .warning
            default: .plain
            }
    }

    /// The system's colour, and how much black it takes to be read on paper: a screen shines, and
    /// its green on white does not.
    fileprivate var color: (of: NSColor, black: CGFloat) {
        switch self {
        case .plain: (.labelColor, 0)
        case .quiet: (.secondaryLabelColor, 0.3)
        case .faint: (.tertiaryLabelColor, 0.3)
        case .gain: (.systemGreen, 0.4)
        case .loss: (.systemRed, 0.25)
        case .warning: (.systemOrange, 0.4)
        }
    }
}

/// The system's colours for paper: of the light appearance, whatever the window shows.
struct ReportPalette: Sendable {
    private let inks: [ReportInk: CGColor]
    let rule: CGColor
    let shade: CGColor

    @MainActor init() {
        func resolved(_ color: NSColor, black: CGFloat = 0) -> CGColor {
            var found = CGColor(gray: 0, alpha: 1)
            NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
                let color = color.usingColorSpace(.sRGB) ?? .black
                found = (color.blended(withFraction: black, of: .black) ?? color).cgColor
            }
            return found
        }
        inks = Dictionary(
            uniqueKeysWithValues: ReportInk.allCases.map {
                ($0, resolved($0.color.of, black: $0.color.black))
            })
        rule = resolved(.separatorColor, black: 0.1)
        shade = resolved(.quaternarySystemFill)
    }

    func color(_ ink: ReportInk) -> CGColor { inks[ink] ?? CGColor(gray: 0, alpha: 1) }
}

/// What the person chooses in the print panel.
struct ReportChoices: Hashable, Sendable {
    var selectedOnly = false
    var showsMemos = false
}

/// How far a page's report is, while it is read.
struct ReportProgress: Equatable, Sendable {
    var done = 0
    var total = 0
}

/// A page with something to print or export says so with an offer. Nothing is read until one of the
/// commands takes it.
@MainActor struct ReportOffer {
    typealias Progress = @MainActor @Sendable (ReportProgress) -> Void

    /// The name of the print job, of the PDF and of the file.
    let name: String
    /// Whether memos show on the page now. Nil where rows have none.
    var showsMemos: Bool?
    /// What is counted while it is read: "transactions".
    var counted: String
    /// The page's tables by name, where there are several: a file has one of them.
    var tables: [String]
    /// Whether Export… writes one of its tables. Not where the page has a file of its own, which it
    /// writes itself.
    var isExported = true
    /// Everything the page's view lists, read or not.
    let read: @MainActor (@escaping Progress) async throws -> Report

    init(
        _ name: String, showsMemos: Bool? = nil, counted: String = "rows",
        tables: [String] = [],
        read: @escaping @MainActor (@escaping Progress) async throws -> Report
    ) {
        self.name = name
        self.showsMemos = showsMemos
        self.counted = counted
        self.tables = tables
        self.read = read
    }
}

/// A page, or a view in one, that can be printed and exported.
@MainActor protocol Reporting: AnyObject {
    /// Nil while there is nothing to print: the commands are dimmed.
    var report: ReportOffer? { get }
}
