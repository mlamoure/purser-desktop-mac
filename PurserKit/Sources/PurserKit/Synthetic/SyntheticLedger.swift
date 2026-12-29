import Foundation

/// The rows behind the synthetic register: made up, the same in every run, and kept in memory.
///
/// Amounts are whole ten-thousandths, as many decimal places as the server writes, so every sum is
/// exact.
struct SyntheticLedger: Sendable {
    struct Account: Sendable {
        let id: String
        let path: String
        let currency: String
        /// The balance after the newest posted row.
        let balance: Int
    }

    struct Row: Sendable, Identifiable {
        let id: String
        let account: Int
        var day: LedgerDay
        var payee: String
        var category: String
        var memo: String?
        var amount: Int
        /// The server calls a row the bank has not listed yet `expected`.
        var cleared: Bool
        /// The account's balance after this row in date order. A row that is not cleared has none.
        fileprivate(set) var balance: Int?
    }

    let accounts: [Account]
    /// Newest first, each account's rows among the others'.
    private(set) var rows: [Row] = []

    /// `rows` in the first account, and a few in each of the others.
    init(accounts: [Account], rows count: Int, today: LedgerDay, seed: UInt64 = 20_261_213) {
        self.accounts = accounts
        var random = SplitMix(state: seed)
        for account in accounts.indices {
            let size = account == 0 ? count : min(count, 60)
            rows += Self.rows(size, account: account, today: today, random: &random)
        }
        // Stable for rows of one day: the account's own order is kept.
        rows = rows.enumerated().sorted {
            ($1.element.day, $0.offset) < ($0.element.day, $1.offset)
        }.map(\.element)
        settleBalances()
    }

    /// Changes the ledger as a write to the server would, and works the balances out again.
    mutating func change(_ body: (inout [Row]) -> Void) {
        body(&rows)
        settleBalances()
    }

    private static func rows(
        _ count: Int, account: Int, today: LedgerDay, random: inout SplitMix
    ) -> [Row] {
        // The newest rows have a day each, so that the top of a register is easy to follow; the
        // rest share the ten years before.
        let distinct = min(count, 120)
        let older = (0..<(count - distinct)).map { _ in
            distinct + Int.random(in: 0..<(3_650 - distinct), using: &random)
        }
        return (Array(0..<distinct) + older.sorted()).enumerated().map { place, age in
            let kind =
                Int.random(in: 0..<100, using: &random) < 10
                ? income.randomElement(using: &random)! : spending.randomElement(using: &random)!
            return Row(
                id: random.identifier(), account: account, day: today.adding(days: -age),
                payee: kind.payee, category: kind.category,
                memo: Int.random(in: 0..<12, using: &random) == 0 ? "Synthetic memo" : nil,
                amount: Int.random(in: kind.cents, using: &random) * 100, cleared: place >= 7)
        }
    }

    private mutating func settleBalances() {
        var after = accounts.map(\.balance)
        for index in rows.indices {
            guard rows[index].cleared else {
                rows[index].balance = nil
                continue
            }
            rows[index].balance = after[rows[index].account]
            after[rows[index].account] -= rows[index].amount
        }
    }

    private typealias Kind = (payee: String, category: String, cents: ClosedRange<Int>)

    private static let income: [Kind] = [
        ("Example Corp Payroll", "income.salary", 310_000...345_000),
        ("Interest Credit", "income.interest", 12...950),
    ]

    private static let spending: [Kind] = [
        ("Northwind Grocers", "expenses.food.groceries", -21_000 ... -1_800),
        ("Contoso Coffee", "expenses.food.coffee", -1_400 ... -350),
        ("Fabrikam Fuel", "expenses.auto.fuel", -9_000 ... -2_500),
        ("Tailspin Transit", "expenses.travel", -650 ... -275),
        ("Adventure Works Outfitters", "expenses.shopping", -24_000 ... -1_500),
        ("Litware Books", "expenses.shopping.books", -4_500 ... -899),
        ("Proseware Pharmacy", "expenses.medical.pharmacy", -8_500 ... -600),
        ("Wingtip Hardware", "expenses.home.improvement", -32_000 ... -1_200),
        ("Coho Vineyard", "expenses.food.restaurants", -16_000 ... -2_400),
        ("Lucerne Utilities", "expenses.utilities.electric_gas", -21_000 ... -6_000),
    ]
}

/// The server's way of writing an amount: four decimal places, `-83.1200`.
func syntheticAmount(_ tenThousandths: Int) -> String {
    let size = tenThousandths.magnitude
    let places = String(size % 10_000)
    let padding = String(repeating: "0", count: 4 - places.count)
    return "\(tenThousandths < 0 ? "-" : "")\(size / 10_000).\(padding)\(places)"
}

/// The reverse, for the amounts of the fixtures and of a write. Nil when it is no such amount.
func syntheticAmount(_ text: String) -> Int? {
    guard let money = Money(text) else { return nil }
    return Int(exactly: NSDecimalNumber(decimal: money.decimal * 10_000))
}

/// SplitMix64: the same numbers from the same seed on every Mac.
struct SplitMix: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }

    /// A UUID (version 4) from the sequence.
    mutating func identifier() -> String {
        let high = (next() & ~0xF000) | 0x4000
        let low = (next() & ~(0b11 << 62)) | (0b10 << 62)
        let digits = [high, low].map {
            let hex = String($0, radix: 16)
            return String(repeating: "0", count: 16 - hex.count) + hex
        }.joined()
        return [(0, 8), (8, 4), (12, 4), (16, 4), (20, 12)]
            .map { String(digits.dropFirst($0.0).prefix($0.1)) }.joined(separator: "-")
    }
}
