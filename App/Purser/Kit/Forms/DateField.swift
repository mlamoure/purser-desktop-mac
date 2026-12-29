import AppKit
import PurserKit

/// A day: the system's date field with its calendar. `t` is today, `+` and `-` step a day, and Return
/// saves as in any other field.
final class DateField: NSDatePicker {
    /// The ledger's day, as the server tells it: near midnight it is not always the Mac's.
    var today: LedgerDay
    /// Called when the person changes the day, not when `value` is set.
    var onChange: ((LedgerDay) -> Void)?
    var earliest: LedgerDay?
    var latest: LedgerDay?

    private let values: Values
    /// A figure was typed since the field got the keyboard: `-` may now separate a day from its
    /// month.
    private var isTyping = false

    init(value: LedgerDay, today: LedgerDay, values: Values) {
        self.today = today
        self.values = values
        super.init(frame: .zero)
        datePickerStyle = .textField
        datePickerElements = .yearMonthDay
        presentsCalendarOverlay = true
        // A day has no time zone; the field's own dates are its first moments in UTC.
        timeZone = .gmt
        calendar = values.calendar(.gmt)
        locale = values.locale
        dateValue = value.start
        target = self
        action = #selector(changed)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    var value: LedgerDay {
        get { LedgerDay(start: dateValue) }
        set { if newValue != value { dateValue = newValue.start } }
    }

    /// A day out of bounds stays as chosen and says so; a field that moves it by itself saves a day
    /// nobody chose.
    var problem: String? {
        if let earliest, value < earliest {
            return "Choose \(values.day(earliest)) or a later date."
        }
        if let latest, value > latest {
            return "Choose \(values.day(latest)) or an earlier date."
        }
        return nil
    }

    override func keyDown(with event: NSEvent) {
        let isReturn = event.specialKey == .carriageReturn || event.specialKey == .enter
        if isReturn, event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift]) {
            return passOnReturn(event)
        }
        let isCommand = !event.modifierFlags.isDisjoint(with: [.command, .control, .option])
        if event.characters?.first?.isNumber == true { isTyping = true }
        switch isCommand || isTyping ? nil : event.characters?.lowercased() {
        case "t": choose(today)
        // On most keyboards + is Shift and =.
        case "+", "=": choose(value.adding(days: 1))
        case "-": choose(value.adding(days: -1))
        default: super.keyDown(with: event)
        }
    }

    override func becomeFirstResponder() -> Bool {
        isTyping = false
        return super.becomeFirstResponder()
    }

    /// Takes a figure that may still get another: the system shows it, and takes it when the
    /// keyboard leaves the field.
    func finishTyping() {
        guard isTyping, let window, window.firstResponder === self else { return }
        window.makeFirstResponder(nil)
        window.makeFirstResponder(self)
    }

    /// The system's field opens its calendar with Return, and neither the sheet nor the row it is in
    /// would be saved. In a table the row takes it, and in a sheet the default button.
    private func passOnReturn(_ event: NSEvent) {
        finishTyping()
        let isInTable = sequence(first: superview, next: { $0?.superview }).contains {
            $0 is NSTableView
        }
        if !isInTable, window?.performKeyEquivalent(with: event) == true { return }
        nextResponder?.keyDown(with: event)
    }

    private func choose(_ day: LedgerDay) {
        guard isEnabled, day != value else { return }
        value = day
        changed()
    }

    @objc private func changed() { onChange?(value) }
}
