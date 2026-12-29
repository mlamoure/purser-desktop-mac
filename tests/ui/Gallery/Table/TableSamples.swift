import AppKit

/// A made-up transaction. Every value follows from its number, so 50,000 of them cost nothing to
/// describe and a test knows what row 31,402 says.
struct SampleRow: Identifiable, Sendable {
    var id: String
    var number = 0
    /// Not a split's line or an account, which have no date and no sign.
    var isTransaction = false
    var payee: String
    var memo: String
    var category: String
    var cents: Int
    var isCleared: Bool
    var lines: [SampleRow]?
    var heads = false

    private static let payees = [
        "Harbor Market", "Fourth Coffee", "Northwind Power", "Blue Yonder Travel", "City Water",
        "Woodgrove Books", "Adventure Cycles", "Lakeside Pharmacy", "Contoso Hardware",
    ]
    private static let categories = [
        "Groceries", "Coffee", "Utilities", "Travel", "Utilities", "Books", "Sport", "Health",
        "Home",
    ]

    init(_ number: Int, splits: Bool = false) {
        id = "t\(number)"
        self.number = number
        isTransaction = true
        let kind = number % Self.payees.count
        payee = Self.payees[kind]
        category = Self.categories[kind]
        memo = number % 4 == 0 ? "Order \(1000 + number)" : ""
        cents = number % 11 == 0 ? 250_000 + number : -(199 + (number * 737) % 48_000)
        isCleared = number > 6
        if splits, number % 3 == 0 {
            category = "Split"
            let share = cents / 3
            lines = [share, share, cents - 2 * share].enumerated().map { index, part in
                SampleRow(
                    id: "t\(number).\(index)", payee: Self.categories[(kind + index) % 9],
                    cents: part)
            }
        }
    }

    init(id: String, payee: String, cents: Int, heads: Bool = false, lines: [SampleRow]? = nil) {
        self.id = id
        self.payee = payee
        memo = ""
        category = ""
        self.cents = cents
        isCleared = true
        self.lines = lines
        self.heads = heads
    }

    var day: String {
        // Newest first, three a day, in months of 28 days.
        let days = 20_000 - number / 3
        let month = days / 28
        return String(format: "%04d-%02d-%02d", 1966 + month / 12, month % 12 + 1, days % 28 + 1)
    }

    /// The amount as the server sends it.
    var amount: String { Self.plain(cents) }

    static func plain(_ cents: Int) -> String {
        "\(cents < 0 ? "-" : "")\(abs(cents) / 100).\(String(format: "%02d", abs(cents) % 100))"
    }

    static func shown(_ cents: Int) -> String {
        let whole = (abs(cents) / 100).formatted(.number.locale(Locale(identifier: "en_US")))
        return "\(cents < 0 ? "-" : "+")$\(whole).\(String(format: "%02d", abs(cents) % 100))"
    }

    static let accounts: [SampleRow] = [
        SampleRow(
            id: "cash", payee: "Cash", cents: 1_284_077, heads: true,
            lines: [
                SampleRow(id: "a1", payee: "Harbor Checking", cents: 418_265),
                SampleRow(id: "a2", payee: "Rainy Day Savings", cents: 865_812),
            ]),
        SampleRow(
            id: "cards", payee: "Credit cards", cents: -94_310, heads: true,
            lines: [SampleRow(id: "a3", payee: "Everyday Card", cents: -94_310)]),
        SampleRow(
            id: "loans", payee: "Loans", cents: -18_250_000, heads: true,
            lines: [SampleRow(id: "a4", payee: "Home Loan", cents: -18_250_000)]),
    ]
}

/// The columns of a register, as a page would describe them.
@MainActor
enum SampleColumns {
    private static let filled = NSImage(
        systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)
    private static let open = NSImage(systemSymbolName: "circle", accessibilityDescription: nil)

    static func register(onClear: ((SampleRow) -> Void)? = nil) -> [TableColumn<SampleRow>] {
        var cleared = TableColumn<SampleRow>("cleared", "Cleared", kind: .mark, sortable: true) {
            !$0.isTransaction
                ? CellContent()
                : CellContent(
                    copyText: $0.isCleared ? "Cleared" : "Not cleared",
                    image: $0.isCleared ? filled : open,
                    help: $0.isCleared ? "Cleared" : "Not cleared")
        }
        cleared.onClick = onClear
        return [
            cleared,
            TableColumn("date", "Date", kind: .date, sortable: true) {
                CellContent($0.isTransaction ? $0.day : "")
            },
            TableColumn("payee", "Payee", sortable: true) {
                CellContent($0.payee, secondary: $0.memo.isEmpty ? nil : $0.memo)
            },
            TableColumn("category", "Category", sortable: true) { CellContent($0.category) },
            amount("amount", "Amount", sortable: true),
            TableColumn("memo", "Memo", hidden: true) { CellContent($0.memo) },
        ]
    }

    static func amount(
        _ id: String, _ title: String, sortable: Bool = false
    ) -> TableColumn<SampleRow> {
        TableColumn(id, title, kind: .amount, sortable: sortable) {
            CellContent(
                SampleRow.shown($0.cents), color: $0.cents < 0 ? .readableRed : nil,
                copyText: $0.amount)
        }
    }

    static var accounts: [TableColumn<SampleRow>] {
        [
            TableColumn("name", "Account", sortable: true) { CellContent($0.payee) },
            amount("balance", "Balance", sortable: true),
        ]
    }

    static func spoken(_ row: SampleRow) -> String {
        [row.payee, SampleRow.shown(row.cents), row.isTransaction ? row.day : "", row.category]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
