import AppKit
import Testing

@testable import PurserKit

@MainActor @Suite struct FieldTests {
    private let values = Values(locale: Locale(identifier: "en_US"), timeZone: .gmt)
    private let german = Values(locale: Locale(identifier: "de_DE"), timeZone: .gmt)
    private let christmas = LedgerDay("2026-12-25")!

    private func key(_ characters: String, _ modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
            windowNumber: 0, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: 0)!
    }

    @Test func dateKeys() {
        let field = DateField(value: christmas, today: LedgerDay("2027-01-01")!, values: values)
        var changes: [String] = []
        field.onChange = { changes.append($0.iso) }
        field.keyDown(with: key("+", .shift))
        field.keyDown(with: key("="))
        field.keyDown(with: key("-"))
        field.keyDown(with: key("t"))
        field.keyDown(with: key("t"))
        #expect(changes == ["2026-12-26", "2026-12-27", "2026-12-26", "2027-01-01"])
        field.value = christmas
        #expect(changes.count == 4 && field.value == christmas)
    }

    @Test func returnInADateIsTheRowsOrTheSheets() {
        final class Row: NSView {
            var keys = 0
            override func keyDown(with event: NSEvent) { keys += 1 }
        }
        let row = Row()
        let field = DateField(value: christmas, today: christmas, values: values)
        row.addSubview(field)
        field.keyDown(with: key("\r"))
        #expect(row.keys == 1 && field.value == christmas)
    }

    @Test func aDayOutOfBoundsStaysAndSaysSo() {
        let field = DateField(value: christmas, today: christmas, values: values)
        field.latest = christmas
        #expect(field.problem == nil)
        field.keyDown(with: key("+"))
        #expect(field.value.iso == "2026-12-26")
        #expect(field.problem == "Choose Dec 25, 2026 or an earlier date.")
        field.earliest = LedgerDay("2026-12-01")
        field.latest = nil
        field.value = LedgerDay("2026-11-30")!
        #expect(field.problem == "Choose Dec 1, 2026 or a later date.")
    }

    private func type(_ text: String, in field: AmountField) {
        field.stringValue = text
        let editor = NSTextView()
        field.textDidChange(
            Notification(name: NSText.didChangeNotification, object: editor))
    }

    @Test func amounts() {
        let field = AmountField(value: Money("-83.1200"), currency: "EUR", values: german)
        var changes: [String?] = []
        field.onChange = { changes.append($0?.string) }
        #expect(field.stringValue == "-83,12")
        type("1.234,5", in: field)
        type("12.50", in: field)
        #expect(field.problem == "Enter an amount, for example 1234,50." && field.value == nil)
        type("1,23456", in: field)
        #expect(field.problem == "Use at most four decimal places." && field.value == nil)
        type("12345678901234567", in: field)
        #expect(field.problem == "Enter a smaller amount.")
        type("", in: field)
        #expect(field.problem == nil)
        #expect(changes == ["1234.5", nil, nil, nil, nil])
        field.value = Money("5")
        #expect(field.stringValue == "5,00" && changes.count == 5)
    }

    /// The server keeps ten places of a price, and fourteen digits before them.
    @Test func aCoinsPriceHasTenPlaces() {
        let field = AmountField(value: nil, currency: "USD", places: 10, values: values)
        type("0.0000123456", in: field)
        #expect(field.problem == nil && field.value == Money("0.0000123456"))
        type("0.00001234567", in: field)
        #expect(field.problem == "Use at most ten decimal places." && field.value == nil)
        type("123456789012345", in: field)
        #expect(field.problem == "Enter a smaller amount.")
    }

    @Test func formProblemsShowWhenTheFieldIsLeft() {
        let state = FormState()
        state.changed("amount", problem: "Enter an amount.")
        #expect(state.problem(in: "amount") == nil)
        state.leave("amount")
        #expect(state.problem(in: "amount") == "Enter an amount.")
        #expect(!state.begin() && !state.isSaving)
        state.changed("amount", problem: nil)
        #expect(state.begin() && state.isSaving)
        #expect(!state.begin())
        _ = state.fail(FieldProblem("date", "the month is closed"), field: nil)
        #expect(state.problem(in: "date") == "The month is closed." && state.failure == nil)
        _ = state.fail(PurserError.unreadable("x"), field: nil)
        #expect(state.failure != nil && !state.isSaving)
        #expect(state.begin() && state.failure == nil && state.problem(in: "date") == nil)
    }

    @Test func filterTokens() {
        let review = FilterChoice.one(
            "state", "State", of: [.init(value: "review", label: "Needs review")])
        let options = FilterOptions(
            accounts: [.init(id: "m", name: "Mortgage", type: "loan")], today: christmas,
            choices: [review, .toggle("voided", "Show voided")])
        var filter = PageFilter(dates: DayRange(start: LedgerDay("2026-12-01")))
        filter.choices = ["voided": FilterChoice.on, "state": "review"]
        filter.accounts.set(.accounts, "m", on: false)
        #expect(
            filter.tokens(options).map { filter.words($0, options, values) }
                == ["From Dec 1, 2026", "Needs review", "Show voided", "Without Mortgage"])
        for token in filter.tokens(options) { filter.remove(token) }
        #expect(filter.isEmpty)
    }

    @Test func aFilterOfAListOrAPayeeNamesItselfInItsToken() {
        // Nothing is read yet: a path is not shown to anybody.
        let list = CategoryList(
            categories: [], accounts: [], account: nil, offer: .init(transfers: false))
        let options = FilterOptions(
            accounts: [], today: christmas,
            choices: [.one("category", "Category", from: list), .payee("payee", "Payee")])
        var filter = PageFilter()
        filter.choices = ["category": "expenses.dining", "payee": "Contoso Coffee"]
        #expect(
            filter.tokens(options).map { filter.words($0, options, values) }
                == ["Category", "Payee: Contoso Coffee"])
        for token in filter.tokens(options) { filter.remove(token) }
        #expect(filter.isEmpty)
    }

    @Test func aSelectedAmountIsNotRed() {
        let label = AmountLabel()
        label.show(Money("-5"), currency: "USD", values: values)
        #expect(label.stringValue == "-$5.00" && label.textColor == .readableRed)
        label.cell?.backgroundStyle = .emphasized
        #expect(label.textColor == .alternateSelectedControlTextColor)
        label.cell?.backgroundStyle = .normal
        #expect(label.textColor == .readableRed)
        label.show(Money("-0.001"), currency: "USD", values: values)
        #expect(label.textColor == .labelColor)
        // Where a part of a cent counts, it is there with its sign.
        label.show(
            Money("-0.004"), currency: "USD", style: AmountStyle(showsParts: true), values: values)
        #expect(label.stringValue == "-$0.0040" && label.textColor == .readableRed)
        label.show(
            nil, currency: "USD", style: AmountStyle(reason: "no cost basis"), values: values)
        #expect(label.stringValue == "—" && label.toolTip == "no cost basis")
    }

    private func place(_ view: NSView) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 80), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = NSStackView(views: [view])
        window.layoutIfNeeded()
        return window
    }

    @Test func aHyphenTypedInADateIsNoStepBack() {
        let dutch = Values(locale: Locale(identifier: "nl_NL"), timeZone: .gmt)
        let field = DateField(value: christmas, today: LedgerDay("2027-01-01")!, values: dutch)
        let window = place(field)
        window.makeFirstResponder(field)
        for text in ["2", "4", "-", "1", "1", "-"] { field.keyDown(with: key(text)) }
        field.finishTyping()
        #expect(field.value.iso == "2026-11-24")
        // The keyboard came anew, so the keys of the field are its own again.
        field.keyDown(with: key("-"))
        #expect(field.value.iso == "2026-11-23")
        field.keyDown(with: key("t"))
        #expect(field.value.iso == "2027-01-01")
    }

    @Test func aRowSendsTheDateItShows() throws {
        let form = form(in: german, isNew: false)
        let window = place(form.date)
        window.makeFirstResponder(form.date)
        form.date.keyDown(with: key("3"))
        try form.check()
        #expect(form.date.value.iso == "2026-12-03")
        #expect(form.fields.date == form.date.value)
        #expect(window.firstResponder === form.date)
    }

    private func form(in values: Values, isNew: Bool) -> RowForm {
        RowForm(
            RowFields(date: christmas, category: "expenses.dining"), today: christmas,
            currency: "EUR", values: values,
            payees: PayeeCompletion(account: nil, client: PurserClient(SyntheticBackend(rows: 1))),
            isNew: isNew
        ) {
            CategoryList(
                categories: [], accounts: [], account: nil,
                offer: .init(moneyIn: $0, transfers: true))
        }
    }

    @Test func aNewRowsAmountIsTypedWithACommaAndWithoutASign() throws {
        let form = form(in: german, isNew: true)
        let amount = try #require(form.amount)
        let direction = try #require(form.direction)
        type("1.238,40", in: amount)
        #expect(form.fields.amount == Money("-1238.40"))
        for wrong in ["-38,40", "+38,40", "38,40-", "38.40"] {
            type(wrong, in: amount)
            #expect(form.fields.amount == nil, "\(wrong)")
            #expect(throws: FieldProblem.self) { try form.check() }
        }
        type("-1", in: amount)
        #expect(amount.problem == "Enter an amount such as 25,00, without a sign.")
        type("38,40", in: amount)
        direction.keyDown(with: arrow(.rightArrow))
        #expect(direction.value == .in && form.fields.amount == Money("38.40"))
        direction.keyDown(with: arrow(.leftArrow))
        #expect(direction.value == .out && form.fields.amount == Money("-38.40"))
        try form.check()
    }

    @Test func anEditedRowsAmountKeepsItsSign() throws {
        let form = form(in: german, isNew: false)
        type("-38,40", in: try #require(form.amount))
        #expect(form.direction == nil && form.fields.amount == Money("-38.40"))
    }

    private func arrow(_ special: NSEvent.SpecialKey) -> NSEvent {
        key(String(special.unicodeScalar), [.function, .numericPad])
    }
}
