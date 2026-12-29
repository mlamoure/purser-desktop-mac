import AppKit
import PurserAPI
import PurserKit
import SwiftUI

/// Amounts, the three fields, a form in a sheet, alerts, Undo and the filter.
final class FormsGallery: NSViewController {
    override func loadView() {
        view = NSHostingView(rootView: FormsGalleryView(purser: PurserClient(SyntheticBackend())))
        // The tabs do not pass on the smallest size SwiftUI asks for.
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(greaterThanOrEqualToConstant: 840),
            view.heightAnchor.constraint(greaterThanOrEqualToConstant: 480),
        ])
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        // Without a nib the system makes a bar with the app's own menu only, and ⌘Z and ⌘A are a
        // menu's. Another gallery may have made some of it.
        let bar = NSApp.mainMenu ?? NSMenu()
        let item =
            bar.item(withTitle: "Edit")
            ?? bar.addItem(withTitle: "Edit", action: nil, keyEquivalent: "")
        let edit = item.submenu ?? NSMenu(title: "Edit")
        for (title, action, key) in [
            ("Undo", "undo:", "z"), ("Redo", "redo:", "Z"), ("Cut", "cut:", "x"),
            ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a"),
        ] where !edit.items.contains(where: { $0.action == Selector((action)) }) {
            edit.addItem(withTitle: title, action: Selector((action)), keyEquivalent: key)
        }
        item.submenu = edit
        NSApp.mainMenu = bar
    }
}

private struct FormsGalleryView: View {
    let purser: PurserClient

    @State private var accounts: [Components.Schemas.AccountOut] = []
    @State private var categories = CategoryList()

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 40) {
                VStack(alignment: .leading, spacing: 24) {
                    AmountSamples()
                    FieldSamples(categories: categories)
                }
                VStack(alignment: .leading, spacing: 24) {
                    FilterSamples(accounts: AccountFilter.Account.list(accounts))
                    WriteSamples(categories: categories)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .task {
            do {
                let accounts = try await purser.call { try await $0.listAccounts().ok.body.json }
                let categories = try await purser.call {
                    try await $0.listCategories().ok.body.json
                }
                self.accounts = accounts
                self.categories = CategoryList(
                    categories: categories, accounts: accounts, account: "assets.checking")
            } catch {
                // Another tab was chosen meanwhile; they load when this one is shown again.
                if Task.isCancelled { return }
                fatalError("no synthetic accounts: \(error)")
            }
        }
    }
}

private let today = LedgerDay("2026-12-26")!

/// A group of the gallery.
private struct Samples<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            content
        }
    }
}

private struct AmountSamples: View {
    private let samples: [(String, Money?, String, AmountStyle)] = [
        ("Balance", Money("284704.35"), "USD", .plain),
        ("Payment", Money("-83.12"), "USD", .plain),
        ("Deposit", Money("2150"), "USD", AmountStyle(sign: .always, colorsGains: true)),
        ("In yen", Money("-12500"), "JPY", .plain),
        ("Estimate", Money("-95"), "USD", AmountStyle(isEstimate: true)),
        ("Not known", nil, "USD", AmountStyle(reason: "no cost basis")),
    ]

    var body: some View {
        Samples(title: "Amounts") {
            Grid(alignment: .trailing, horizontalSpacing: 20, verticalSpacing: 6) {
                GridRow {
                    Text("")
                    Text("SwiftUI")
                    Text("AppKit")
                    Text("Selected")
                }
                .foregroundStyle(.secondary)
                ForEach(samples, id: \.0) { name, money, currency, style in
                    GridRow {
                        Text(name).gridColumnAlignment(.leading)
                        AmountText(money: money, currency: currency, style: style)
                        AmountLabelSample(money: money, currency: currency, style: style)
                            .fixedSize()
                        AmountLabelSample(
                            money: money, currency: currency, style: style, isSelected: true
                        )
                        .fixedSize()
                        .padding(.horizontal, 4)
                        .background(Color(nsColor: .selectedContentBackgroundColor))
                    }
                }
            }
        }
    }
}

private struct AmountLabelSample: NSViewRepresentable {
    let money: Money?
    let currency: String
    let style: AmountStyle
    var isSelected = false

    func makeNSView(context: Context) -> AmountLabel { AmountLabel() }

    func updateNSView(_ label: AmountLabel, context: Context) {
        label.show(money, currency: currency, style: style, values: context.environment.values)
        label.cell?.backgroundStyle = isSelected ? .emphasized : .normal
    }
}

private struct FieldSamples: View {
    let categories: CategoryList
    @State private var state = FormState()
    @State private var day = today.adding(days: -2)
    @State private var category: String? = "expenses.food.groceries"
    @State private var amount = Money("-83.12")
    @Environment(\.values) private var values

    var body: some View {
        Samples(title: "Fields") {
            Form {
                FormRow("Date", field: "date") {
                    DateFieldView(value: $day, today: today, latest: today.adding(days: 1))
                }
                FormRow("Category", field: "category") {
                    CategoryFieldView(value: $category, list: categories)
                }
                FormRow("Amount", field: "amount") {
                    AmountFieldView(value: $amount, currency: "USD")
                }
            }
            .formStyle(.columns)
            .environment(\.formState, state)
            Text(verbatim: "\(day.iso) · \(category ?? "none") · \(amount?.string ?? "none")")
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("fields")
        }
    }
}

private struct FilterSamples: View {
    let accounts: [AccountFilter.Account]
    @State private var filter = {
        var filter = PageFilter(dates: DayRange(start: LedgerDay("2026-12-01")))
        filter.choices["state"] = "review"
        filter.accounts.set(.types, "loan", on: false)
        return filter
    }()

    private var options: FilterOptions {
        FilterOptions(
            accounts: accounts, today: today,
            choices: [
                .one(
                    "state", "State",
                    of: [
                        .init(value: "review", label: "Needs review"),
                        .init(value: "cleared", label: "Cleared"),
                    ]),
                .toggle("voided", "Show voided"),
            ])
    }

    var body: some View {
        Samples(title: "Filter") {
            FilterButton(filter: $filter, options: options)
            FilterTokens(filter: $filter, options: options)
        }
        .frame(width: 380, alignment: .leading)
    }
}

/// A form, alerts and Undo, against a stand-in for a server.
private struct WriteSamples: View {
    let categories: CategoryList
    @State private var category = "Groceries"
    @State private var answer = "none"
    @State private var window: NSWindow?

    var body: some View {
        Samples(title: "Writes") {
            Text(verbatim: "Category: \(category)").accessibilityIdentifier("category")
            Text(verbatim: "Answer: \(answer)").accessibilityIdentifier("answer")
            WrappingRow(spacing: 8) {
                Button("New Payment…") {
                    with { NewPayment(categories: categories).present(in: $0) }
                }
                Button("Change Category") { change("Dining", refuses: false) }
                Button("Change Category Once") { change("Rent", refuses: true) }
                Button("Void…") { void() }
                Button("Mark Paid…") { markPaid() }
                Button("Show Error") {
                    with {
                        Alerts.show(
                            PurserError.refused(
                                status: 409, code: "not_open",
                                message: "the occurrence is not open",
                                retryAfter: nil), in: $0)
                    }
                }
            }
            .frame(width: 380, alignment: .leading)
        }
        .background(WindowSample(window: $window))
    }

    private func with(_ action: (NSWindow) -> Void) { window.map(action) }

    private func write(_ action: @escaping (NSWindow) async throws -> Void) {
        with { window in
            Task {
                do { try await action(window) } catch { Alerts.show(error, in: window) }
            }
        }
    }

    private func change(_ new: String, refuses: Bool) {
        write { window in
            let old = category
            try await UndoableWrite(name: "Change Category") {
                category = new
            } reverse: {
                if refuses {
                    throw PurserError.refused(
                        status: 409, code: nil, message: "the transaction is matched",
                        retryAfter: nil)
                }
                category = old
            }.perform(in: window)
        }
    }

    private func void() {
        write { window in
            let isSure = await Alerts.confirm(
                "Void this transaction?", detail: "It stays in the register, crossed out.",
                action: "Void Transaction", undoable: false, in: window)
            guard isSure else {
                answer = "kept"
                return
            }
            try await UndoableWrite.irreversibly(in: window) { answer = "voided" }
        }
    }

    private func markPaid() {
        write { window in
            let paid = await Alerts.confirm(
                "Mark this bill as paid?", detail: nil, action: "Mark Paid", undoable: true,
                in: window)
            answer = paid ? "paid" : "not paid"
        }
    }
}

private struct NewPayment: View {
    let categories: CategoryList
    @State private var payee = ""
    @State private var day = today
    @State private var category: String?
    @State private var amount: Money?

    var body: some View {
        FormSheet(title: "New Payment", action: "Add Payment", save: save) {
            FormRow("Payee", field: "payee") { TextField("Payee", text: $payee).labelsHidden() }
            FormRow("Date", field: "date") { DateFieldView(value: $day, today: today) }
            FormRow("Category", field: "category") {
                CategoryFieldView(value: $category, list: categories)
            }
            FormRow("Amount", field: "amount") {
                AmountFieldView(value: $amount, currency: "USD")
            }
        }
    }

    private func save() async throws {
        try await Task.sleep(for: .milliseconds(200))
        guard let amount else { throw FieldProblem("amount", "Enter an amount.") }
        if payee.isEmpty {
            throw PurserError.refused(
                status: 422, code: nil, message: "a payment needs a payee", retryAfter: nil)
        }
        if amount.isZero { throw FieldProblem("amount", "Amount must not be zero.") }
    }
}

private struct WindowSample: NSViewRepresentable {
    @Binding var window: NSWindow?

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        Task { if window !== view.window { window = view.window } }
    }
}
