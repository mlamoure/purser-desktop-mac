import AppKit
import PurserKit

/// The fields of a row of the register: a new one's, or those of a row that is edited.
@MainActor
final class RowForm {
    let date: DateField
    let payee: PayeeField
    /// Nil where the category is not the person's to pick.
    private(set) var category: CategoryField?
    /// Nil for a split, whose amount is changed with its lines.
    private(set) var amount: AmountField?
    let memo = NSTextField(string: "")
    /// Asked for a new row only: the amount of a row that is there has its sign.
    private(set) var direction: DirectionControl?

    /// Called with what the fields hold, after each change of theirs.
    var onChange: ((RowFields) -> Void)?
    private(set) var fields: RowFields { didSet { onChange?(fields) } }

    private let categories: (_ moneyIn: Bool) -> CategoryList
    private var isMoneyIn: Bool
    private let hint = RowNote(wrappingLabelWithString: "")

    /// `isNew`: the form asks which way the money goes, and a payee brings the category it usually
    /// has while none is chosen.
    init(
        _ fields: RowFields, today: LedgerDay, currency: String, values: Values,
        payees: PayeeCompletion, lockedCategory: Bool = false, lockedAmount: Bool = false,
        isNew: Bool = false, categories: @escaping (_ moneyIn: Bool) -> CategoryList
    ) {
        self.fields = fields
        self.categories = categories
        isMoneyIn = fields.amount.map { !$0.isNegative } ?? false
        date = DateField(value: fields.date, today: today, values: values)
        payee = PayeeField(value: fields.payee, completion: payees)
        if !lockedCategory {
            category = CategoryField(value: fields.category.nonblank, list: categories(isMoneyIn))
        }
        if !lockedAmount {
            amount = AmountField(
                value: isNew ? fields.amount?.unsigned : fields.amount, currency: currency,
                values: values)
            amount?.takesSign = !isNew
        }
        if isNew { direction = DirectionControl(MoneyDirection(of: fields.amount)) }
        memo.stringValue = fields.memo
        memo.placeholderString = "Memo"
        memo.usesSingleLineMode = true
        memo.cell?.isScrollable = true
        for (field, label) in [
            (date, "Date"), (payee, "Payee"), (category, "Category or account"),
            (amount, "Amount"), (memo, "Memo"), (direction, MoneyDirection.label),
        ] as [(NSView?, String)] { field?.setAccessibilityLabel(label) }
        connect(isNew: isNew)
    }

    private func connect(isNew: Bool) {
        date.onChange = { [weak self] in self?.fields.date = $0 }
        payee.onChange = { [weak self] in self?.fields.payee = $0 }
        category?.onChange = { [weak self] in self?.fields.category = $0 ?? "" }
        amount?.onChange = { [weak self] in self?.changed($0) }
        direction?.onChange = { [weak self] _ in self?.changed(self?.amount?.value) }
        guard isNew else { return }
        payee.onChoose = { [weak self] in
            guard let self, let usual = $0.category, fields.category.isEmpty,
                category?.stringValue.isEmpty == true
            else { return }
            category?.value = usual
            fields.category = usual
        }
    }

    /// Money in and money out have other categories first.
    private func changed(_ amount: Money?) {
        let amount = direction.map { side in amount.map(side.value.signed) } ?? amount
        fields.amount = amount
        let isIn: Bool
        if let direction {
            isIn = direction.value == .in
        } else {
            guard let amount, !amount.isZero else { return }
            isIn = !amount.isNegative
        }
        guard isIn != isMoneyIn else { return }
        isMoneyIn = isIn
        category?.list = categories(isMoneyIn)
    }

    /// The new row is for another account now: what was typed stays, and what the fields offer is
    /// that account's.
    func move(currency: String, payees: PayeeCompletion) {
        amount?.currency = currency
        payee.completion = payees
        category?.list = categories(isMoneyIn)
    }

    /// Takes the memo, whose field tells of no change, and throws what is wrong with a field.
    func check() throws {
        // The day that is shown, also when its last figure was typed just now.
        date.finishTyping()
        if fields.date != date.value { fields.date = date.value }
        fields.memo = String(memo.stringValue.prefix(RowFields.longestMemo))
        for problem in [date.problem, category?.problem, amount?.problem] {
            if let problem { throw FieldProblem("", problem) }
        }
        // A category typed and then emptied is no wish for another one.
        if let category, category.value == nil { fields.category = "" }
    }

    var cells: [String: NSView] {
        var cells: [String: NSView] = ["date": date, "payee": payee]
        cells["category"] = category
        cells["amount"] = amount
        return cells
    }

    /// The memo, and under it what becomes of the row.
    lazy var secondLine: NSView = {
        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        hint.maximumNumberOfLines = 2
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let line = NSStackView(views: [direction, memo].compactMap(\.self))
        line.spacing = 8
        let stack = MemoStack(views: [line, hint])
        stack.hint = hint
        // The table sets its frame, which is as wide as the row's fields.
        stack.translatesAutoresizingMaskIntoConstraints = true
        // It has no height until the table gives it one.
        stack.setClippingResistancePriority(.defaultLow, for: .vertical)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 3
        line.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        hint.isHidden = true
        return stack
    }()

    /// True when the second line became higher or lower.
    func show(hint words: String?) -> Bool {
        let before = secondLine.fittingSize.height
        hint.stringValue = words ?? ""
        hint.isHidden = words == nil
        return secondLine.fittingSize.height != before
    }
}

/// Money Out or Money In. Tab stops at it whatever the Mac's keyboard setting is, because nothing
/// else says which way a new row's money goes; the arrow keys choose.
final class DirectionControl: NSSegmentedControl {
    private(set) var value: MoneyDirection
    var onChange: ((MoneyDirection) -> Void)?

    init(_ value: MoneyDirection) {
        self.value = value
        super.init(frame: .zero)
        let all = MoneyDirection.allCases
        segmentCount = all.count
        for (place, direction) in all.enumerated() { setLabel(direction.title, forSegment: place) }
        trackingMode = .selectOne
        controlSize = .small
        selectedSegment = all.firstIndex(of: value) ?? 0
        target = self
        action = #selector(chosen)
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override var acceptsFirstResponder: Bool { isEnabled }
    override var canBecomeKeyView: Bool { isEnabled && !isHiddenOrHasHiddenAncestor }

    override func keyDown(with event: NSEvent) {
        let step =
            switch event.specialKey {
            case .leftArrow: -1
            case .rightArrow: 1
            default: 0
            }
        guard step != 0 else { return super.keyDown(with: event) }
        let place = min(max(selectedSegment + step, 0), segmentCount - 1)
        guard place != selectedSegment else { return }
        selectedSegment = place
        chosen()
    }

    @objc private func chosen() {
        value = MoneyDirection.allCases[selectedSegment]
        onChange?(value)
    }
}

/// Tells the words under the memo where to wrap: by itself a label is as wide as its words.
private final class MemoStack: NSStackView {
    weak var hint: NSTextField?

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        if let hint, hint.preferredMaxLayoutWidth != size.width {
            hint.preferredMaxLayoutWidth = size.width
        }
    }
}

extension String {
    fileprivate var nonblank: String? { isEmpty ? nil : self }
}
