import Foundation

// What the form asks the server while it is filled in.

/// A transaction with a split that the form can copy.
public struct SplitTransaction: Decodable, Hashable, Sendable, Identifiable {
    public let id: String
    let date: LedgerDay
    let amount: Money
    let lines: Int?

    private enum CodingKeys: String, CodingKey {
        case id, date, amount
        case lines = "split_lines"
    }
}

extension PurserClient {
    /// The newest splits on an account, of one payee when there is one.
    public func splits(on account: String, payee: String) async throws -> [SplitTransaction] {
        struct Page: Decodable { let items: [SplitTransaction] }
        let payee = payee.trimmingCharacters(in: .whitespacesAndNewlines)
        let request = APIRequest.get(
            "/transactions",
            query: [("account", account), ("limit", "50")]
                + (payee.isEmpty ? [] : [("payee", payee)]))
        return try await get(request, as: Page.self).items.filter { ($0.lines ?? 0) > 0 }
    }

    /// The lines of a transaction's split. Nil when it is no longer one.
    public func splitLines(of id: SplitTransaction.ID) async throws -> [ScheduleSplit.Line]? {
        struct Transaction: Decodable {
            struct Split: Decodable { let lines: [Line] }
            struct Line: Decodable {
                let target: String
                let amount: Money
                let memo: String?
                let takesDifference: Bool?

                private enum CodingKeys: String, CodingKey {
                    case target, amount, memo
                    case takesDifference = "takes_difference"
                }
            }
            let split: Split?
        }
        return try await get(.get("/transactions/\(id)"), as: Transaction.self).split?.lines.map {
            ScheduleSplit.Line(
                category: $0.target, amount: $0.amount, memo: $0.memo ?? "",
                takesDifference: $0.takesDifference ?? false)
        }
    }

    /// Payees that start with what is typed.
    public func payees(like text: String, on account: String) async throws -> [String] {
        struct Payees: Decodable {
            struct Payee: Decodable { let payee: String }
            let items: [Payee]
        }
        return try await get(
            .get("/payees", query: [("account", account), ("q", text)]), as: Payees.self
        ).items.map(\.payee)
    }
}

extension ScheduleForm {
    /// Whether a line can take its amount from the loan's terms: the loan itself, or the category
    /// beside it.
    public func offersLoanTerms(_ line: ScheduleSplit.Line) -> Bool {
        if line.fromLoanTerms { return true }
        let loans = Set(accounts.filter { $0._type == "loan" }.map { "[\($0.path)]" })
        guard let category = line.category, !category.isEmpty,
            split.lines.contains(where: { loans.contains($0.category ?? "") })
        else { return false }
        return !line.isTransfer || loans.contains(category)
    }

    /// The choices for the category field, or for a line of the split.
    public func categories(
        _ categories: [Account], amount: Money?, transfers: Bool = true
    ) -> CategoryList {
        let isMoneyIn = amount.map { !$0.isNegative && !$0.isZero } ?? false
        return CategoryList(
            categories: categories, accounts: accounts, account: account,
            offer: .init(moneyIn: isMoneyIn, transfers: transfers))
    }

    public var accountName: String { accounts.first { $0.path == account }?.name ?? account }

    /// Under "Card payment": which statement sizes it.
    public var statementWords: String? {
        card.map { card in
            card.statementCloseDay.map { "Sized from the statement that closes on day \($0)." }
                ?? "Set the card's statement closing day for this to take effect."
        }
    }
}

extension Values {
    /// "Dec 3, 2026 · -$120.00 · 3 lines"
    public func words(_ split: SplitTransaction, currency: String) -> String {
        [
            day(split.date), money(split.amount, currency: currency),
            count(split.lines ?? 0, "line", "lines"),
        ].joined(separator: " · ")
    }
}
