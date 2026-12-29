/// A line of one of the tables of Performance and Allocation.
public struct AnalysisRow<Column: Hashable & Sendable>: Identifiable, Hashable, Sendable {
    public let id: String
    public var cells: [Column: HoldingCell]
    public var isTotal = false
    /// The colour that stands for it, beside its name.
    public var swatch: ChartTone?
    /// Its bar, from 0 to 1 of the width.
    public var bar: AnalysisBar?
    /// The page Return opens.
    public var route: Route?
    /// The holding Classify Holding is about.
    public var holding: ClassifiedHolding?
    /// How the row is told to the agent.
    public var anchor: AgentAnchor?
    /// The lines it opens to. Nil in a list that has none.
    public var children: [AnalysisRow]?

    init(id: String, _ cells: [Column: HoldingCell]) {
        self.id = id
        self.cells = cells
    }

    /// The row for VoiceOver: each figure after the name of its column, its signs and units as words.
    public func spoken(_ titles: [(column: Column, title: String)]) -> String {
        titles.enumerated().compactMap { index, column in
            guard let cell = cells[column.column], !cell.text.isEmpty || cell.detail != nil else {
                return nil
            }
            let words = [cell.text, cell.detail].compactMap(\.self).filter { !$0.isEmpty }
                .map(Self.said).joined(separator: ", ")
            // The first column is what the row is.
            return index == 0 ? words : "\(column.title) \(words)"
        }.joined(separator: ", ")
    }

    private static func said(_ text: String) -> String {
        guard text != Values.missing else { return "not known" }
        return text.components(separatedBy: " · ").map { part in
            var part = part
            if part.hasPrefix("-") { part = "minus " + part.dropFirst() }
            if part.hasPrefix("+") { part = "plus " + part.dropFirst() }
            if part.hasSuffix(" pts") { part = part.dropLast(3) + "points" }
            return part
        }.joined(separator: ", ")
    }

    /// This row and those under it.
    public var all: [AnalysisRow] { [self] + (children ?? []).flatMap(\.all) }
}

/// Where a bar starts and ends, for drawing only.
public struct AnalysisBar: Hashable, Sendable {
    public let start: Double
    public let end: Double
    public let tone: ChartTone
    /// What it shows, for who cannot see it: `Up $1,968.18`
    public var words = ""
}

/// A holding whose mix can be set.
public struct ClassifiedHolding: Hashable, Sendable {
    public let symbol: String
    public let name: String?
}
