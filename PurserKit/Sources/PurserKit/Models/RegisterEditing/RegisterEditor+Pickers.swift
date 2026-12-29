import Foundation
import PurserAPI

extension RegisterEditor {
    // MARK: Rows to choose from

    /// The rule that could link these two, and the next ones like them.
    func linkModel(_ first: String, _ second: String) -> LinkModel {
        LinkModel(ids: [first, second], client: client, words: AttentionWords(values: values))
    }

    public func linkModel(_ pair: TransferPair) -> LinkModel {
        linkModel(pair.outgoingID, pair.incomingID)
    }

    /// Without its page nobody reads the words any more.
    private var values: Values {
        page?.context?.values ?? page?.sessionValues
            ?? Values(locale: .current, timeZone: .current)
    }

    /// Rows on `target` of the same amount the other way round. A read that fails stops nobody.
    func partners(of row: RegisterTransaction, on target: String) async
        -> TransferPartners?
    {
        try? await client.get(
            .get(
                "/matching/transfer-partners",
                query: [("transaction_id", row.id), ("account", target)]),
            as: TransferPartners.self)
    }

    private func pickerRow(
        _ id: String, _ date: LedgerDay?, _ name: String, _ amount: Money, note: String,
        pair: TransferPair? = nil
    ) -> RowPicker.Row {
        return RowPicker.Row(
            id: id, date: page?.context?.day(date) ?? values.day(date), name: name,
            amount: values.money(amount, currency: currency), note: note,
            spoken: [
                name, values.spokenMoney(amount, currency: currency), values.day(date, .long),
                note,
            ].joined(separator: ", "), pair: pair)
    }

    private func apart(_ days: Int) -> String {
        "\(values.count(days, "day", "days")) apart"
    }

    public func picker(_ found: TransferPartners, target: String, of row: RegisterTransaction)
        -> RowPicker
    {
        let name = page?.context?.names.name(target) ?? target
        let rows = found.rows.map { other in
            pickerRow(
                other.id, other.date,
                other.payee?.nonblank ?? other.description?.nonblank ?? "no bank text",
                other.amount, note: apart(other.daysApart))
        }
        let isIn = row.isMoneyIn
        return RowPicker(
            title: "Link this to one?",
            question:
                "\(name) has \(rows.count == 1 ? "a transaction" : "transactions") of the same amount.",
            action: "Link", none: "",
            noneAction: "None, Record a Transfer \(isIn ? "from" : "to") \(name)",
            links: { [self] in linkModel(row.id, $0.id) },
            load: { (rows, rows.first?.id) })
    }

    /// Links the row to the partner that was picked: the credit is the side the money came to.
    public func link(_ row: RegisterTransaction, toPartner picker: RowPicker) async throws
        -> String?
    {
        guard let other = picker.chosenRow else { return nil }
        return row.isMoneyIn
            ? try await link(outgoing: other.id, incoming: row.id, picker.options)
            : try await link(outgoing: row.id, incoming: other.id, picker.options)
    }

    /// Every row that could be the other side of a transfer, over the whole history.
    public func transferPicker(_ row: RegisterTransaction) -> RowPicker {
        RowPicker(
            title: "Find Transfer", action: "Link Transfer",
            reading: "Looking for the other side…",
            none: "No transaction on another account has this amount the other way round.",
            canReject: true,
            links: { [self] in linkModel(row.id, $0.id) },
            load: { [self] in
                let pairs = try await client.get(
                    .get("/matching/transfer-candidates", query: [("transaction", row.id)]),
                    as: [TransferPair].self)
                let rows = pairs.map { pair in
                    let side = pair.otherSide(from: row.id)
                    return pickerRow(
                        pair.otherID(from: row.id), side.date,
                        side.text?.nonblank ?? "no bank text", side.amount,
                        note: side.account ?? "", pair: pair)
                }
                return (rows, rows.first?.id)
            })
    }

    public func link(_ picker: RowPicker) async throws -> String? {
        guard let pair = picker.chosenRow?.pair else { return nil }
        return try await link(pair, picker.options)
    }

    /// Refuses the chosen pair for good, and reads the rest again.
    public func reject(_ picker: RowPicker) async throws {
        guard let pair = picker.chosenRow?.pair else { return }
        try await reject(pair)
        await picker.read()
    }

    /// The bank transfers a manual one could be.
    public func bankTransferPicker(_ row: RegisterTransaction) -> RowPicker {
        typealias Found = Components.Schemas.CandidatesOut
        return RowPicker(
            title: "Find Transfer", question: "Which bank transfer matches this transaction?",
            action: "Match", none: "No matching bank transfers near that date.",
            load: { [self] in
                let found = try await client.get(
                    .get("/expected/\(row.id)/candidates"), as: Found.self)
                let rows = found.rows.compactMap { other -> RowPicker.Row? in
                    guard let amount = Money(other.amount) else { return nil }
                    return pickerRow(
                        other.transactionId, LedgerDay(other.date),
                        other.payee?.nonblank ?? other.description?.nonblank ?? "no bank text",
                        amount, note: apart(abs(other.daysApart)))
                }
                let best = found.rows.first { Money($0.amountDifference)?.isZero ?? false }
                return (rows, best?.transactionId)
            })
    }

    /// The bank rows around a planned row's day that could have paid it.
    public func paymentPicker(_ row: RegisterTransaction) -> RowPicker {
        RowPicker(
            title: "Mark Paid", question: "Which bank transaction paid this? (±10 days)",
            action: "Mark Paid", none: "No bank transactions near that date.",
            load: { [self] in
                let page = try await client.get(
                    .get(
                        "/transactions",
                        query: [
                            ("account", account), ("status", "posted"), ("status", "pending"),
                            ("start", row.date.adding(days: -10).iso),
                            ("end", row.date.adding(days: 10).iso), ("limit", "25"),
                        ]), as: RegisterPage.self)
                let found = page.items.filter {
                    $0.id != row.id && $0.scheduleID == nil && !$0.securitiesTrade
                        && !$0.valueChange && !$0.startingBalance
                }
                let rows = found.map { other in
                    pickerRow(
                        other.id, other.date,
                        other.payee?.nonblank ?? other.description?.nonblank ?? "no bank text",
                        other.amount ?? .zero,
                        note: apart(abs(row.date.ordinal - other.date.ordinal)))
                }
                // Return marks what is chosen, so only a row of the same amount is chosen.
                return (rows, found.first { $0.amount == row.amount }?.id)
            })
    }

    public func pay(_ row: RegisterTransaction, _ picker: RowPicker) async throws
        -> BankTextQuestion?
    {
        guard let bankRow = picker.chosenRow else { return nil }
        return try await pay(row, with: bankRow.id)
    }

    public func link(_ row: RegisterTransaction, toBankTransfer picker: RowPicker) async throws {
        guard let bankRow = picker.chosenRow else { return }
        try await link(row, toBankTransfer: bankRow.id)
    }

    /// How Mark Paid goes for a row: without a bank feed there is no bank row to match.
    public enum Payment: Hashable, Sendable {
        case pickRow
        case pickTransfer
        case postAsEntered
    }

    public func payment(_ row: RegisterTransaction) -> Payment {
        guard page?.edited?.fed.hasFeed == false else { return .pickRow }
        let other = row.transferAccountPath.flatMap(fed)
        return other?.hasFeed == true ? .pickTransfer : .postAsEntered
    }
}
