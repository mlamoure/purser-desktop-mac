import Foundation
import Observation
import PurserAPI

/// A position as its forms need it.
public struct EditablePosition: Identifiable, Hashable, Sendable {
    public let id: String
    public let account: String
    public let symbol: String
    public let name: String?
    public let quantity: String
    public let costBasis: String?
    public let tracksLots: Bool
    public let isClosed: Bool

    init(_ position: Components.Schemas.PositionOut) {
        id = position.id
        account = position.accountId
        symbol = position.symbol
        name = position.name
        quantity = position.quantity
        costBasis = position.costBasis
        tracksLots = position.tracksLots == true
        isClosed = position.closedAt != nil
    }

    public var holdsNothing: Bool { Money(quantity)?.isZero == true }

    /// What can be recorded: an open one takes a purchase, one with shares a split, and an empty
    /// one can be closed.
    public func allows(_ action: PositionForm.Action) -> Bool {
        switch action {
        case .add: false
        case .setQuantity, .buy: !isClosed
        case .split: !isClosed && !holdsNothing
        }
    }

    public var canClose: Bool { !isClosed && holdsNothing }

    /// Closes it: what is recorded of it stays.
    public var closing: APIRequest { .json("PATCH", "/positions/\(id)", ["closed": true]) }
}

/// A new position, or something that happened to one, as the person fills it in.
@MainActor @Observable public final class PositionForm: Identifiable {
    public enum Action: Hashable, Sendable { case add, setQuantity, buy, split }

    /// Why the form cannot be sent, by its field.
    public struct Problem: LocalizedError, Equatable {
        public let field: String
        public let message: String
        public var errorDescription: String? { message }
    }

    /// A lot of the broker's list that the purchase may be.
    public struct Candidate: Identifiable, Hashable, Sendable {
        public let id: String
        public let label: String
        let day: LedgerDay?
    }

    public let action: Action
    public let account: String
    public let position: EditablePosition?

    public var symbol = ""
    /// `security` or `crypto`. Nil follows what the server knows the symbol as.
    public var chosenKind: String?
    public var quantity = ""
    public var costBasis = ""
    public var price = ""
    public var fees = ""
    /// The trade date, the day of the count or the day the split took effect.
    public var day: LedgerDay
    public var isPaidWithCash = false
    /// Nil until the person chooses; empty for a new lot.
    public var chosenLot: String?
    public var newShares = ""
    public var oldShares = "1"
    public var cashInLieu = ""
    public var lotMethod = "fifo"

    private var lots = SpendingPart<Bool, LotsRead>()
    private var settings = SpendingPart<Bool, [Components.Schemas.SymbolSettingOut]>()
    @ObservationIgnored private let session: AppSession
    @ObservationIgnored private let client: PurserClient
    @ObservationIgnored private let reads: Reads

    /// Nil without a server, or before it is known which day it is.
    public init?(
        _ action: Action, account: String, position: EditablePosition? = nil, session: AppSession
    ) {
        guard let client = session.client, let reads = session.reads, let today = session.today
        else { return nil }
        self.action = action
        self.account = account
        self.position = position
        self.session = session
        self.client = client
        self.reads = reads
        day = today
        if action == .setQuantity, let position, let now = Money(position.quantity) {
            quantity = values.editableQuantity(now)
        }
        if action == .add {
            settings.read(.get("/prices/symbols"), about: true, from: reads)
        } else if action == .buy, let position, position.tracksLots {
            lots.read(
                .get(
                    "/positions/\(position.id)/lots", query: [("status", "all"), ("limit", "200")]),
                about: true, from: reads)
        }
    }

    private var values: Values { session.values }
    public var currency: String {
        session.accounts.first { $0.id == account }?.currency ?? "USD"
    }
    public var today: LedgerDay { session.today ?? day }

    public var title: String {
        let symbol = position?.symbol ?? ""
        return switch action {
        case .add: "Add Position"
        case .setQuantity: "Set Quantity of \(symbol)"
        case .buy: "Record Buy of \(symbol)"
        case .split: "Record Split of \(symbol)"
        }
    }

    public var button: String {
        switch action {
        case .add: "Add Position"
        case .setQuantity: "Set Quantity"
        case .buy: "Record Buy"
        case .split: "Record Split"
        }
    }

    // MARK: A new position

    private var symbolKey: String { symbol.trimmingCharacters(in: .whitespaces).uppercased() }

    private var storedKind: String {
        settings.answer?.value.first { $0.symbol == symbolKey }?.kind?.value1?.rawValue
            ?? "security"
    }

    public var kind: String { chosenKind ?? storedKind }

    /// What choosing a type means for a symbol the server knows as crypto.
    public var kindNote: String? {
        guard action == .add, storedKind == "crypto" else { return nil }
        return kind == "crypto"
            ? "\(symbolKey) is already crypto, priced from Coinbase."
            : "\(symbolKey) is crypto: adding it as a stock or fund makes it one for every "
                + "account that holds it."
    }

    /// Beside the field: `now 1,200.50`, or that it is unknown.
    public var basisNow: String {
        position?.costBasis.map { "now \(values.quantity($0))" } ?? "unknown now"
    }

    // MARK: Which lot a purchase is

    /// The lots of the broker's list that were bought on that day and that nothing else is.
    public var candidates: [Candidate] {
        (lots.answer?.value.lots ?? []).filter { Self.isLinkable($0, on: day) }.map { lot in
            let words =
                ["\(values.quantity(lot.remaining)) shares"]
                + [lot.plan, lot.externalRef].compactMap(\.self)
            return Candidate(
                id: lot.id,
                label: "Lot acquired \(values.day(LedgerDay(lot.acquiredOn))) "
                    + "(\(words.joined(separator: ", ")))", day: LedgerDay(lot.acquiredOn))
        }
    }

    static func isLinkable(_ lot: LotRead, on day: LedgerDay) -> Bool {
        lot.origin.value1 == .capture && LedgerDay(lot.acquiredOn) == day
            && (lot.status.value1 == .open || lot.status.value1 == .closed)
            && lot.linkedBy == nil && lot.awardVestId == nil
    }

    /// The only one is taken as the purchase; of several the person chooses. Empty for a new lot,
    /// nil while nothing is chosen.
    public var lot: String? {
        let found = candidates
        if let chosenLot, chosenLot.isEmpty || found.contains(where: { $0.id == chosenLot }) {
            return chosenLot
        }
        return found.count > 1 ? nil : found.first?.id ?? ""
    }

    // MARK: Sending

    /// The button waits for what the form cannot be sent without.
    public var isReady: Bool {
        func filled(_ text: String) -> Bool {
            !text.trimmingCharacters(in: .whitespaces).isEmpty
        }
        return switch action {
        case .add: filled(symbol) && filled(quantity)
        case .setQuantity: filled(quantity)
        case .buy:
            filled(quantity) && filled(price) && lot != nil
                && (position?.tracksLots != true || lots.answer != nil || lots.problem != nil)
        case .split: filled(newShares) && filled(oldShares)
        }
    }

    /// What the server gets, or the first thing that is wrong.
    public func request() throws(Problem) -> APIRequest {
        guard day <= today else { throw Problem(field: "day", message: "Not after today.") }
        let on = JSONValue.string(day.iso)
        var body: [String: JSONValue]
        switch action {
        case .add:
            guard !symbolKey.isEmpty else {
                throw Problem(field: "symbol", message: "Enter a symbol.")
            }
            let count = try number(quantity, "quantity")
            body = [
                "symbol": .string(symbol.trimmingCharacters(in: .whitespaces)),
                "quantity": .string(count.string), "as_of": on,
            ]
            if let basis = try basis(of: count) { body["cost_basis"] = .string(basis.string) }
            if kind != storedKind { body["kind"] = .string(kind) }
            return .json("POST", "/accounts/\(account)/positions", .object(body))
        case .setQuantity:
            let count = try number(quantity, "quantity")
            body = [
                "kind": "set_quantity", "occurred_on": on, "quantity": .string(count.string),
            ]
            if let basis = try basis(of: count) { body["cost_basis"] = .string(basis.string) }
        case .buy:
            let shares = try number(quantity, "quantity")
            if shares.isZero {
                throw Problem(field: "quantity", message: "Enter the shares bought.")
            }
            body = [
                "kind": "buy", "occurred_on": on, "quantity": .string(shares.string),
                "price": .string(try number(price, "price").string),
                "funded_from": isPaidWithCash ? "cash" : "none",
            ]
            if let fees = try optional(fees, "fees") { body["fees"] = .string(fees.string) }
            guard let lot else {
                throw Problem(field: "lot", message: "Choose which lot this purchase is.")
            }
            if !lot.isEmpty { body["link_lot"] = .string(lot) }
        case .split:
            let (new, old) = (
                try whole(newShares, "newShares"), try whole(oldShares, "oldShares")
            )
            if new == old {
                throw Problem(field: "newShares", message: "A split changes the number of shares.")
            }
            body = [
                "kind": "split", "occurred_on": on, "split_numerator": .number(new),
                "split_denominator": .number(old),
            ]
            if let cash = try optional(cashInLieu, "cashInLieu") {
                body["cash_in_lieu"] = .string(cash.string)
                if position?.tracksLots == true { body["lot_method"] = .string(lotMethod) }
            }
        }
        return .json("POST", "/positions/\(position?.id ?? "")/events", .object(body))
    }

    /// The server keeps ten decimal places of shares and prices.
    private func number(_ typed: String, _ field: String) throws(Problem) -> Money {
        if typed.trimmingCharacters(in: .whitespaces).isEmpty {
            throw Problem(field: field, message: "Enter a number.")
        }
        guard let amount = values.amount(typed, currency: currency) else {
            throw Problem(field: field, message: "This is not a number.")
        }
        if amount.isNegative { throw Problem(field: field, message: "Not below zero.") }
        if amount.decimalPlaces > 10 {
            throw Problem(field: field, message: "At most 10 decimal places.")
        }
        return amount
    }

    /// The number in a field as it was read, to stand beside it. Nil while it is none.
    public func reading(_ field: String) -> String? {
        let (typed, isMoney): (String, Bool)
        switch field {
        case "quantity": (typed, isMoney) = (quantity, false)
        case "newShares": (typed, isMoney) = (newShares, false)
        case "oldShares": (typed, isMoney) = (oldShares, false)
        case "price": (typed, isMoney) = (price, true)
        case "fees": (typed, isMoney) = (fees, true)
        case "costBasis": (typed, isMoney) = (costBasis, true)
        case "cashInLieu": (typed, isMoney) = (cashInLieu, true)
        default: return nil
        }
        return (try? number(typed, field)).map {
            values.asRead($0, currency: isMoney ? currency : nil)
        }
    }

    private func optional(_ typed: String, _ field: String) throws(Problem) -> Money? {
        typed.trimmingCharacters(in: .whitespaces).isEmpty ? nil : try number(typed, field)
    }

    /// Never the old one: a count without a basis leaves it to the server what is known.
    private func basis(of count: Money) throws(Problem) -> Money? {
        let basis = try optional(costBasis, "costBasis")
        if basis != nil, count.isZero {
            throw Problem(field: "costBasis", message: "0 shares have no cost basis.")
        }
        return basis
    }

    private func whole(_ typed: String, _ field: String) throws(Problem) -> Decimal {
        let amount = try number(typed, field)
        guard !amount.isZero, amount.decimalPlaces == 0 else {
            throw Problem(field: field, message: "Enter a whole number above zero.")
        }
        return amount.decimal
    }

    /// Records it. What the person has to know after it, or nil.
    public func save() async throws -> String? {
        let answer = try await client.write(try request())
        Self.refresh(reads, account: account, position: position?.id)
        guard action == .buy else { return nil }
        let days =
            (try? answer.decode(Components.Schemas.PositionEventResult.self))?
            .unallocatedBeforeCapture?.map { values.day(LedgerDay($0.occurredOn)) } ?? []
        guard !days.isEmpty else { return nil }
        return "\(values.count(days.count, "sale", "sales")) between this purchase and the capture "
            + "day (\(days.joined(separator: ", "))) took shares from no lot: reverse and record "
            + "\(days.count == 1 ? "it" : "them") again to take \(days.count == 1 ? "it" : "them") "
            + "from this lot."
    }

    /// Reads again everything a change of a position shows in.
    static func refresh(
        _ reads: Reads, account: String, position: String?, lot: String? = nil
    ) {
        let path = "/accounts/\(account)"
        reads.refresh(
            "/accounts", "/holdings/portfolio", "/investments/performance", "/transactions", path,
            "\(path)/positions", "\(path)/holdings/summary", "\(path)/realized-gains",
            "\(path)/awards")
        if let position { reads.refresh("/positions/\(position)/lots") }
        if let lot { reads.refresh("/lots/\(lot)") }
    }
}
