import PurserAPI

/// The outline of the holdings, from one answer of the server and the lots that were opened.
struct HoldingsRows {
    /// The lots of a holding.
    enum Lots {
        case loading
        case failed(String)
        case read(LotsRead)
    }

    /// What the page shows, for a question about one of its rows.
    struct Shown: Equatable {
        var group: String?
        var columns: HoldingColumnSet?
        var period: InvestmentPeriod?
        var benchmarks: [String]?
        var asOf: LedgerDay?
    }

    let read: PortfolioRead
    /// On an account's own page: its holdings stand without a heading.
    let isAccountPage: Bool
    var search = ""
    let shown: Shown
    let values: Values
    let lots: (_ position: String) -> Lots
    /// Positions of the account page that hold nothing any more.
    var sold: [Components.Schemas.PositionOut] = []

    private var find: String { search.trimmingCharacters(in: .whitespaces) }

    private func matches(_ symbol: String, _ name: String?) -> Bool {
        find.isEmpty || symbol.localizedStandardContains(find)
            || name?.localizedStandardContains(find) == true
    }

    private var grouping: HoldingsGrouping {
        read.groupBy.value1.flatMap { HoldingsGrouping(rawValue: $0.rawValue) } ?? .account
    }

    private func cells(_ currency: String) -> HoldingCells {
        HoldingCells(currency: currency, benchmark: read.benchmark, values: values)
    }

    private func accounts(_ count: Int) -> String { values.count(count, "account", "accounts") }

    // MARK: The outline

    func rows() -> [HoldingsRow] {
        var rows: [HoldingsRow]
        if isAccountPage {
            rows = read.accounts.flatMap(lines)
            if let row = soldHoldings { rows.append(row) }
        } else if grouping == .account {
            let byID = Dictionary(
                read.accounts.map { ($0.accountId, $0) }, uniquingKeysWith: { first, _ in first })
            let sections = read.sections.map { section in
                (section, section.accountIds.compactMap { byID[$0] }.compactMap(account))
            }.filter { !$0.1.isEmpty }
            rows =
                read.sections.count > 1
                ? sections.map { heading($0.0, $0.1) } : sections.flatMap(\.1)
        } else {
            let sections = read.sections.map { ($0, holdings($0)) }.filter { !$0.1.isEmpty }
            rows =
                grouping == .holding
                ? sections.flatMap(\.1) : sections.map { heading($0.0, $0.1) }
        }
        // What is found is some of the holdings, and the total is of all.
        if !rows.isEmpty, find.isEmpty, let total { rows.append(total) }
        return rows
    }

    private func heading(
        _ section: Components.Schemas.PortfolioSectionOut, _ rows: [HoldingsRow]
    ) -> HoldingsRow {
        let kind: ChoiceKind =
            switch grouping {
            case .taxType: .taxTreatment
            case .assetClass: .assetClass
            default: .investmentGroup
            }
        var row = HoldingsRow(
            id: "section:\(section.key):\(section.currency)", kind: .section,
            name: values.choice(kind, section.key),
            detail: grouping == .taxType
                ? Self.taxNotes[section.key] : accounts(section.accountIds.count))
        let cells = cells(section.currency)
        row.cells[.value] =
            section.total == nil
            ? HoldingCell("Mixed currencies", exact: "") : cells.money(section.total)
        row.currency = section.total == nil ? nil : section.currency
        if section.unrealizedGain != nil {
            row.cells[.totalGain] = cells.gain(section.unrealizedGain)
        }
        row.children = rows
        return row
    }

    private static let taxNotes = [
        "taxable": "gains are taxed when you sell", "tax_deferred": "taxed when you withdraw",
        "tax_free": "no tax on growth",
    ]

    /// The server's totals. It adds up no gain of all accounts, and neither does this.
    private var total: HoldingsRow? {
        guard let first = read.totals.first else { return nil }
        var row = HoldingsRow(id: "total", kind: .total, name: "Total")
        guard read.totals.count == 1 else {
            row.cells[.value] = HoldingCell("Mixed currencies", exact: "")
            return row
        }
        let cells = cells(first.currency)
        row.currency = first.currency
        if isAccountPage, let account = read.accounts.first {
            row.cells = cells.cells(account)
        } else if grouping == .holding, let all = read.sections.first, read.sections.count == 1,
            all.unrealizedGain != nil
        {
            row.cells[.totalGain] = cells.gain(all.unrealizedGain)
        }
        row.cells[.value] = cells.money(first.total)
        return row
    }

    // MARK: Accounts

    private func account(_ account: PortfolioAccount) -> HoldingsRow? {
        let lines = lines(account)
        if !find.isEmpty, lines.isEmpty { return nil }
        let source =
            account.source == "manual"
            ? "Entered in Purser"
            : account.feedProvider.map { "From \(values.choice(.bankProvider, $0))" }
        let words = [
            values.choice(.investmentKind, account.investmentKind.value1?.rawValue),
            values.choice(.taxTreatment, account.taxTreatment.value1?.rawValue), source,
            LedgerDay(account.asOf ?? "").map { "as of \(values.day($0))" },
        ]
        var row = HoldingsRow(
            id: account.accountId, kind: .account, name: account.name,
            detail: words.compactMap(\.self).joined(separator: " · "))
        row.cells = cells(account.currency).cells(account)
        row.currency = account.currency
        row.children = lines
        row.account = account.accountId
        row.route = .account(account.accountId, transaction: nil)
        row.anchor = AgentAnchor(
            label: "Account · \(account.name)",
            anchor: ["kind": "account", "account_id": .string(account.accountId)])
        return row
    }

    private func lines(_ account: PortfolioAccount) -> [HoldingsRow] {
        var rows = account.lines.enumerated().filter { matches($1.symbol, $1.name) }.map {
            line($1, id: "\(account.accountId):\($0):\($1.symbol)", in: account)
        }
        guard find.isEmpty else { return rows }
        if rows.isEmpty {
            rows.append(
                HoldingsRow(
                    id: "\(account.accountId):none", kind: .note,
                    name: "No holdings reported for this account yet."))
        }
        var cash = HoldingsRow(id: "\(account.accountId):cash", kind: .cash, name: "Cash")
        cash.cells = cells(account.currency).cells(
            cash: account.cash, weight: account.cashWeightPct)
        cash.currency = account.currency
        cash.account = account.accountId
        rows.append(cash)
        return rows + (account.unvested ?? []).map { unvested($0, in: account) }
    }

    private func line(_ line: PortfolioLine, id: String, in account: PortfolioAccount)
        -> HoldingsRow
    {
        let lots = line.openLots.flatMap { $0 > 0 ? values.count($0, "lot", "lots") : nil }
        let words = [line.name, lots].compactMap(\.self).filter { !$0.isEmpty }
        var row = HoldingsRow(
            id: id, kind: .holding, name: line.symbol,
            detail: words.isEmpty ? nil : words.joined(separator: " · "))
        row.flags = HoldingFlag.of(line, currency: account.currency, values: values)
        row.cells = cells(account.currency).cells(.init(line))
        row.currency = account.currency
        place(&row, line, in: account)
        if lots != nil, let position = line.positionId {
            row.children = lotRows(position, of: row, currency: account.currency)
        }
        return row
    }

    /// What a holding of one account leads to, and what a question about it names.
    private func place(
        _ row: inout HoldingsRow, _ line: PortfolioLine, in account: PortfolioAccount
    ) {
        row.account = account.accountId
        row.symbol = line.symbol
        row.position = line.positionId
        // A description of the feed's is no holding with a page.
        if !line.unpriceable {
            row.route = .holding(account: account.accountId, symbol: line.symbol)
        }
        row.anchor = AgentAnchor(
            label: "Holding · \(line.symbol) in \(account.name)",
            anchor: shown.anchor(line.symbol, account: account.accountId))
    }

    /// `150 units`; what is known of them when some are not.
    static func units(_ award: Components.Schemas.UnvestedOut, _ values: Values) -> String {
        if award.complete { return values.quantity(award.units) }
        let known = Money(award.units).map { !$0.isZero && !$0.isNegative } ?? false
        return known ? "At least \(values.quantity(award.units))" : Values.missing
    }

    private func unvested(_ award: Components.Schemas.UnvestedOut, in account: PortfolioAccount)
        -> HoldingsRow
    {
        let units = Self.units(award, values)
        var words = ["not in this total", "\(units) units"]
        if units != Values.missing, let value = Money(award.value) {
            words[1] += " ≈ \(values.money(value, currency: account.currency)) at today's price"
        }
        if let day = LedgerDay(award.nextVestDate ?? "") {
            words.append(
                "next vest \(values.day(day)), \(values.quantity(award.nextVestUnits)) units")
        }
        var row = HoldingsRow(
            id: "\(account.accountId):unvested:\(award.symbol)", kind: .unvested,
            name: "Unvested \(award.symbol)", detail: words.joined(separator: " · "))
        row.account = account.accountId
        row.symbol = award.symbol
        row.route = .holding(account: account.accountId, symbol: award.symbol)
        return row
    }

    private var soldHoldings: HoldingsRow? {
        let sold = sold.filter { matches($0.symbol, $0.name) }
        guard !sold.isEmpty else { return nil }
        var row = HoldingsRow(
            id: "sold", kind: .soldHoldings, name: "Sold holdings",
            detail: values.count(sold.count, "holding", "holdings"))
        row.children = sold.map { position in
            var row = HoldingsRow(
                id: "sold:\(position.id)", kind: .sold, name: position.symbol,
                detail: position.name)
            row.account = position.accountId
            row.symbol = position.symbol
            row.position = position.id
            row.route = .holding(account: position.accountId, symbol: position.symbol)
            row.anchor = AgentAnchor(
                label: "Holding · \(position.symbol)",
                anchor: shown.anchor(position.symbol, account: position.accountId))
            return row
        }
        return row
    }

    // MARK: Holdings of several accounts

    private func holdings(_ section: Components.Schemas.PortfolioSectionOut) -> [HoldingsRow] {
        let byID = Dictionary(
            read.accounts.map { ($0.accountId, $0) }, uniquingKeysWith: { first, _ in first })
        var rows = section.holdings.filter { matches($0.symbol, $0.name) }.map { holding in
            let id = "\(section.key):\(holding.symbol):\(holding.currency)"
            let holders = accounts(holding.accountIds.count { byID[$0] != nil })
            let words = [holding.name, of(holding) ?? holders, mix(holding)]
            var row = HoldingsRow(
                id: id, kind: .holding, name: holding.symbol,
                detail: words.compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · "))
            row.flags = HoldingFlag.of(holding)
            row.cells = cells(holding.currency).cells(.init(holding))
            row.currency = holding.currency
            row.symbol = holding.symbol
            row.route = holding.accountIds.first.map {
                .holding(account: $0, symbol: holding.symbol)
            }
            row.anchor = AgentAnchor(
                label: "Holding · \(holding.symbol) across \(holders)",
                anchor: shown.anchor(
                    holding.symbol, taxType: grouping == .taxType ? section.key : nil))
            row.children = holding.parts.compactMap { part in
                byID[part.accountId].flatMap { self.part(part, of: id, in: $0) }
            }
            return row
        }
        if find.isEmpty, let cash = Money(section.cash), !cash.isZero {
            var row = HoldingsRow(
                id: "\(section.key):cash", kind: .cash, name: "Cash in your accounts")
            row.cells = cells(section.currency).cells(cash: section.cash, weight: nil)
            row.currency = section.currency
            rows.append(row)
        }
        return rows
    }

    /// How much of the security counts in this class, when that is not all of it.
    private func of(_ holding: PortfolioHolding) -> String? {
        guard grouping == .assetClass, let part = Money(holding.partPct), part < Money("100")!
        else { return nil }
        return "\(values.plainPercent(holding.partPct)) of it"
    }

    private func mix(_ holding: PortfolioHolding) -> String? {
        guard grouping == .assetClass else { return nil }
        return switch holding.mixFrom?.value1 {
        case .set: values.choice(.mixOrigin, holding.mixOrigin?.value1?.rawValue ?? "manual")
        // Its flag says so already.
        case .crypto: holding.kind == "crypto" ? nil : "crypto"
        case .cash: "account cash"
        case nil: nil
        }
    }

    /// The holding in one of its accounts. By asset class it is the server's share of the line.
    private func part(
        _ part: Components.Schemas.PortfolioPartOut, of holding: String,
        in account: PortfolioAccount
    ) -> HoldingsRow? {
        let known = account.lines.indices.contains(part.line) ? account.lines[part.line] : nil
        guard let line = part.scaled ?? known else { return nil }
        var row = HoldingsRow(
            id: "\(holding):\(part.accountId):\(part.line)", kind: .holding, name: account.name,
            detail: values.choice(.investmentKind, account.investmentKind.value1?.rawValue))
        var figures = HoldingCells.Figures(line)
        figures.weight = part.weightPct
        row.cells = cells(account.currency).cells(figures)
        row.currency = account.currency
        place(&row, line, in: account)
        return row
    }

    // MARK: Lots

    private func lotRows(_ position: String, of holding: HoldingsRow, currency: String)
        -> [HoldingsRow]
    {
        func note(_ words: String) -> HoldingsRow {
            HoldingsRow(id: "\(holding.id):note", kind: .note, name: words)
        }
        func row(_ kind: HoldingsRow.Kind, _ id: String, _ name: String, _ detail: String? = nil)
            -> HoldingsRow
        {
            var row = HoldingsRow(id: "\(holding.id):\(id)", kind: kind, name: name, detail: detail)
            row.account = holding.account
            row.symbol = holding.symbol
            row.position = position
            row.route = holding.route
            return row
        }
        let read: LotsRead
        switch lots(position) {
        case .loading: return [note("Loading lots…")]
        case .failed(let reason): return [note("Could not load the lots: \(reason)")]
        case .read(let found): read = found
        }
        let cells = cells(currency)
        let (account, symbol) = (holding.account ?? "", holding.symbol ?? "")
        var rows = read.lots.map { lot in
            let day = values.day(LedgerDay(lot.acquiredOn))
            var row = row(.lot(lot.id), lot.id, day, Self.words(lot, values))
            row.cells = cells.cells(
                lot, isCrypto: read.position.kind?.value1 == .crypto)
            row.currency = currency
            row.anchor = AgentAnchor(
                label: "Lot · \(symbol) · \(day)",
                anchor: Self.anchor(account: account, symbol: symbol, lot: lot.id))
            return row
        }
        if let left = Money(read.summary.unallocatedQuantity), !left.isZero, !left.isNegative {
            var row = row(.notInLot, "not in a lot", "Not in a lot")
            row.cells = cells.cells(
                notInLot: read.summary.unallocatedQuantity, value: read.unallocatedValue)
            row.currency = currency
            row.anchor = AgentAnchor(
                label: "\(symbol) not in a lot",
                anchor: Self.anchor(account: account, symbol: symbol, lot: nil))
            rows.append(row)
        }
        if read.nextCursor != nil {
            rows.append(row(.note, "every lot", "Every lot of \(symbol)"))
        }
        return rows
    }

    /// `Payroll · long Mar 3, 2027`: where a lot came from, and when it turns long-term.
    static func words(_ lot: LotRead, _ values: Values) -> String? {
        let source =
            lot.plan
            ?? (lot.acquisition == "unknown" ? nil : values.choice(.acquisition, lot.acquisition))
        let long = LedgerDay(lot.longOn ?? "").map { "long \(values.day($0))" }
        let words = [source, long].compactMap(\.self)
        return words.isEmpty ? nil : words.joined(separator: " · ")
    }

    static func anchor(
        account: String, symbol: String, lot: String?, benchmark: String? = nil
    ) -> JSONValue {
        var anchor: [String: JSONValue] = [
            "kind": "lot", "account_id": .string(account), "symbol": .string(symbol),
        ]
        if let lot { anchor["lot_id"] = .string(lot) }
        if let benchmark {
            anchor["benchmark"] = .array(benchmark == "none" ? [] : [.string(benchmark)])
        }
        return .object(anchor)
    }
}

extension HoldingsRows.Shown {
    /// A holding as the web names it to the agent: one account's, or one across the scope.
    func anchor(_ symbol: String, account: String? = nil, taxType: String? = nil) -> JSONValue {
        var anchor: [String: JSONValue] = [
            "kind": "holding", "symbol": .string(symbol),
            "columns": .string(columns?.rawValue ?? "custom"),
        ]
        if let account {
            anchor["account_id"] = .string(account)
        } else {
            if let group { anchor["group"] = .string(group) }
            if let taxType { anchor["tax_treatment"] = .string(taxType) }
        }
        if let period {
            anchor["period"] = .string(period.rawValue)
            if let benchmarks {
                anchor["benchmark"] = .array(benchmarks.prefix(1).map { .string($0) })
            }
        }
        if let asOf { anchor["as_of"] = .string(asOf.iso) }
        return .object(anchor)
    }
}

extension HoldingFlag {
    static func of(_ line: PortfolioLine, currency: String, values: Values) -> [HoldingFlag] {
        var flags = of(
            isCrypto: line.kind?.value1 == .crypto, isManual: line.manualPrice == true,
            isStale: line.stalePrice, hasNoPrice: line.noPrice, isNoTicker: line.unpriceable,
            isOutOfRange: line.valueOutOfRange,
            priceDay: LedgerDay(line.priceAsOf ?? "").map { values.day($0) })
        if let cash = Money(line.inTransit) {
            flags.append(
                HoldingFlag(
                    words: "\(values.money(cash, currency: currency)) in transit",
                    meaning: "Money from a sale that has not reached the account yet.",
                    isWarning: false))
        }
        return flags
    }

    static func of(_ holding: PortfolioHolding) -> [HoldingFlag] {
        of(
            isCrypto: holding.kind == "crypto", isManual: holding.manualPrice,
            isStale: holding.stalePrice, hasNoPrice: holding.noPrice,
            isNoTicker: holding.unpriceable, isOutOfRange: holding.valueOutOfRange, priceDay: nil)
    }

    private static func of(
        isCrypto: Bool, isManual: Bool, isStale: Bool, hasNoPrice: Bool, isNoTicker: Bool,
        isOutOfRange: Bool, priceDay: String?
    ) -> [HoldingFlag] {
        let known: [(Bool, String, String, Bool)] = [
            (isCrypto, "crypto", "Priced by a crypto provider, around the clock.", false),
            (isManual, "manual price", "This price was entered by hand.", false),
            (
                isStale, "stale",
                priceDay.map { "The last price is from \($0)." } ?? "The last price is an old one.",
                true
            ),
            (hasNoPrice, "no price", "No price is known, so it counts for nothing.", true),
            (isNoTicker, "not a ticker", "The feed sent a description, not a ticker.", true),
            (
                isOutOfRange, "check the share count",
                "The value is far outside what is plausible. The number of shares may be wrong.",
                true
            ),
        ]
        return known.filter(\.0).map { HoldingFlag(words: $0.1, meaning: $0.2, isWarning: $0.3) }
    }
}
