import PurserAPI

/// A figure of a holding, an account or a lot, as a table shows it.
public struct HoldingCell: Hashable, Sendable {
    public var text: String
    /// Quieter words beside it: the percent of a gain.
    public var detail: String?
    public var tone = ChartTone.plain
    /// The exact figure, for sorting, Copy and a file.
    public var exact: String?
    /// Why it is not known.
    public var reason: String?
    /// What a rate is measured over. The exact figure does not say it, so a file has it beside.
    public var basis: String?

    init(
        _ text: String, detail: String? = nil, tone: ChartTone = .plain, exact: String? = nil,
        reason: String? = nil, basis: String? = nil
    ) {
        self.text = text
        self.detail = detail
        self.tone = tone
        self.exact = exact
        self.reason = reason
        self.basis = basis
    }

    /// A dash, with why there is no figure when that is known.
    static func none(_ reason: String? = nil) -> HoldingCell {
        HoldingCell(Values.missing, tone: .secondary, exact: "", reason: reason)
    }
}

/// What is unusual about a holding: a word in its row, and what it means.
public struct HoldingFlag: Hashable, Sendable {
    public let words: String
    public let meaning: String
    /// It may need something from the person.
    public let isWarning: Bool
}

/// A line of the holdings: a group, an account, a holding, a lot and what stands beside them.
public struct HoldingsRow: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// Accounts of one group, a tax type or an asset class.
        case section
        case account
        case holding
        case lot(String)
        /// The shares of a holding that no lot has.
        case notInLot
        case cash
        case unvested
        /// Holdings that were sold, and one of them.
        case soldHoldings, sold
        /// Words where rows are missing.
        case note
        case total
    }

    public let id: String
    public let kind: Kind
    public let name: String
    /// Quieter words after the name.
    public var detail: String?
    public var flags: [HoldingFlag] = []
    public var cells: [HoldingColumn: HoldingCell] = [:]
    /// What its amounts are in. Nil for a row that has none, or has them of several.
    public var currency: String?
    /// Nil for a row that never opens.
    public var children: [HoldingsRow]?
    /// Where Return leads.
    public var route: Route?
    /// The account it is in, when it is one account's.
    public var account: String?
    public var symbol: String?
    public var position: String?
    public var anchor: AgentAnchor?

    init(id: String, kind: Kind, name: String, detail: String? = nil) {
        self.id = id
        self.kind = kind
        self.name = name
        self.detail = detail
    }

    /// It heads others: bold, and never one of the selected holdings.
    public var isHeading: Bool {
        switch kind {
        case .section, .account, .soldHoldings, .total: true
        default: false
        }
    }

    /// It stays under the holdings, whatever they are sorted by.
    public var staysLast: Bool {
        switch kind {
        case .notInLot, .cash, .unvested, .soldHoldings, .note, .total: true
        default: false
        }
    }

    /// The quieter words of its cell, with what needs attention first: the end is what a narrow
    /// column cuts.
    public var words: String? {
        let words =
            flags.filter(\.isWarning).map(\.words) + [detail].compactMap(\.self)
            + flags.filter { !$0.isWarning }.map(\.words)
        return words.isEmpty ? nil : words.joined(separator: " · ")
    }

    /// Its name, its value and its gain, for VoiceOver.
    public var spoken: String {
        var parts = [name] + [words].compactMap(\.self)
        let figures: [(HoldingColumn, String)] = [
            (.value, "value"), (.totalGain, "total gain"), (.periodGain, "gain in the period"),
        ]
        for (column, word) in figures {
            guard let cell = cells[column], !cell.text.isEmpty else { continue }
            let figure =
                cell.text == Values.missing
                ? "not known" : cell.text.replacing("-", with: "minus ", maxReplacements: 1)
            parts.append([word, figure, cell.detail].compactMap(\.self).joined(separator: " "))
        }
        return parts.joined(separator: ", ")
    }
}

// MARK: Changes

extension HoldingsRow {
    /// This row and those under it that have figures of their own: holdings, lots, and the shares
    /// of no lot. What a group or the total adds up is not a change of its own.
    var figured: [HoldingsRow] {
        let isOwn =
            switch kind {
            case .holding, .lot, .notInLot: true
            default: false
            }
        return (isOwn ? [self] : []) + (children ?? []).flatMap(\.figured)
    }

    /// The position or the lot, as a notice of a change names it.
    var recordID: String? {
        if case .lot(let id) = kind { id } else { position }
    }

    /// Whether what is held, or what it is worth, is another.
    func differs(from other: HoldingsRow) -> Bool {
        [HoldingColumn.shares, .value, .costBasis, .totalGain].contains {
            cells[$0]?.exact != other.cells[$0]?.exact
        }
    }
}
