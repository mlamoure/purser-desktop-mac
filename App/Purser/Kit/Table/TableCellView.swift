import AppKit

/// One cell: its words, a second quieter part, a sign, the page's own view, a field while the row
/// is edited, or a grey bar while the row is not read yet. Laid out by hand, because a screen of
/// these is laid out for every frame of a scroll.
final class TableCellView: NSTableCellView {
    private let words = TableLabel()
    /// Made for the first row that has one: most columns never do.
    private var quiet: TableLabel?
    private var sign: NSButton?
    /// The small symbol before the words.
    private var symbol: NSImageView?
    private var hosted: NSView?
    private var bar: TableBar?
    private var kind = ColumnKind.text
    private var lines = 1
    /// The height the row has when it is not being edited: a taller row keeps its cells on top.
    private var lineHeight: CGFloat = 0
    private var content = CellContent()

    /// The page's field, while its row is edited.
    private(set) var editor: NSView?

    static let textSize = NSFont.systemFontSize
    private static let quietFont = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
    /// Shared: making a font for each cell shows in a fast scroll.
    private static let fonts: [Bool: (words: NSFont, figures: NSFont)] = [
        false: (
            .systemFont(ofSize: textSize),
            .monospacedDigitSystemFont(ofSize: textSize, weight: .regular)
        ),
        true: (
            .systemFont(ofSize: textSize, weight: .semibold),
            .monospacedDigitSystemFont(ofSize: textSize, weight: .semibold)
        ),
    ]

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(words)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    /// What the cell says, without its quieter part.
    var text: String { words.string }
    var wordColor: NSColor { words.color }

    /// Shows a row's cell; nil `content` is a row that is not read yet.
    func show(
        _ content: CellContent?, kind: ColumnKind, isBold: Bool, lines: Int, lineHeight: CGFloat,
        signTarget: (AnyObject, Selector)?
    ) {
        self.kind = kind
        self.lines = lines
        self.lineHeight = lineHeight
        showBar(content == nil && kind != .mark && kind != .custom)
        let content = content ?? CellContent()
        self.content = content
        let fonts = Self.fonts[isBold]!
        words.alignment = kind == .amount ? .right : kind == .mark ? .center : .natural
        words.show(
            content.view == nil ? content.text : "",
            font: kind == .amount || kind == .date ? fonts.figures : fonts.words)
        words.isStruck = content.isStruck
        showQuiet(content.view == nil ? content.secondary ?? "" : "")
        showSymbol(content.view == nil && kind == .text ? content.symbol : nil)
        toolTip = content.help
        hideEmptyWords()
        host(content.view)
        showSign(content, target: signTarget)
        applyColors()
        needsLayout = true
    }

    private func showQuiet(_ text: String) {
        if quiet == nil, !text.isEmpty {
            let label = TableLabel()
            addSubview(label)
            quiet = label
        }
        quiet?.alignment = words.alignment
        quiet?.show(text, font: Self.quietFont)
    }

    private func showSymbol(_ image: NSImage?) {
        if symbol == nil, image != nil {
            let view = NSImageView()
            view.symbolConfiguration = .init(
                pointSize: NSFont.smallSystemFontSize, weight: .regular)
            // The row's sentence says what it stands for.
            view.setAccessibilityElement(false)
            view.cell?.setAccessibilityElement(false)
            addSubview(view)
            symbol = view
        }
        if symbol?.image !== image { symbol?.image = image }
        symbol?.isHidden = image == nil || editor != nil
    }

    /// The row in words, in the one cell that speaks for it. Made when it is asked for.
    var sentence: (() -> String)?

    override func accessibilityLabel() -> String? { sentence?() }

    weak var host: (any TableHost)?
    /// The second line of fields and the reason a save failed. They reach across the row, but are
    /// the first edited cell's, because assistive apps see nothing of a row but its cells.
    var below: NSView? {
        didSet {
            guard below !== oldValue else { return }
            if oldValue?.superview === self { oldValue?.removeFromSuperview() }
            if let below { addSubview(below) }
            needsLayout = true
        }
    }

    /// Puts the page's field in the cell, or takes it out.
    func edit(with editor: NSView?) {
        guard editor !== self.editor else { return }
        if self.editor?.superview === self { self.editor?.removeFromSuperview() }
        self.editor = editor
        if let editor { addSubview(editor) }
        hosted?.isHidden = editor != nil
        symbol?.isHidden = editor != nil || symbol?.image == nil
        showsSign()
        hideEmptyWords()
        needsLayout = true
    }

    /// Hidden, and not only blank, or VoiceOver would stop at them.
    private func hideEmptyWords() {
        words.isHidden = editor != nil || words.string.isEmpty
        if let quiet { quiet.isHidden = editor != nil || quiet.string.isEmpty }
    }

    private func host(_ view: NSView?) {
        guard view !== hosted else { return }
        if hosted?.superview === self { hosted?.removeFromSuperview() }
        hosted = view
        if let view {
            view.isHidden = editor != nil
            addSubview(view)
        }
    }

    private func showSign(_ content: CellContent, target: (AnyObject, Selector)?) {
        guard let image = content.image, kind == .mark else {
            // Kept for the next row: making a button shows in a fast scroll.
            sign?.isHidden = true
            return
        }
        let button = sign ?? NSButton(title: "", target: nil, action: nil)
        if sign == nil {
            button.isBordered = false
            button.imagePosition = .imageOnly
            button.refusesFirstResponder = true
            addSubview(button)
            sign = button
        }
        if button.image !== image { button.image = image }
        button.target = target?.0
        button.action = target?.1
        button.isEnabled = target != nil
        // A sign that is no button is not a dimmed one.
        (button.cell as? NSButtonCell)?.imageDimsWhenDisabled = false
        showsSign()
        button.setAccessibilityLabel(content.help ?? content.text)
    }

    private func showsSign() {
        sign?.isHidden = editor != nil || content.image == nil || kind != .mark
    }

    private func showBar(_ on: Bool) {
        if on, bar == nil {
            let view = TableBar()
            addSubview(view)
            bar = view
        }
        bar?.isHidden = !on
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyColors() }
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        applyColors()
    }

    /// On the selection's colour a red amount cannot be read, so a selected row uses the system's. On
    /// the grey of a selected row without the keyboard its own colours are too faint.
    func applyColors() {
        let isSelected = backgroundStyle == .emphasized
        let isGrey = !isSelected && (superview as? NSTableRowView)?.isSelected == true
        let color = isGrey ? content.color?.onGreyRow : content.color
        let quiet: NSColor = isGrey ? .readableQuiet : .secondaryLabelColor
        words.color = isSelected ? .alternateSelectedControlTextColor : color ?? .labelColor
        self.quiet?.color =
            isSelected ? .quietOnSelection : quiet
        symbol?.contentTintColor = isSelected ? .alternateSelectedControlTextColor : quiet
        sign?.contentTintColor = isSelected ? .alternateSelectedControlTextColor : color ?? quiet
    }

    override func layout() {
        super.layout()
        if below != nil { host?.layOutBelow(in: self) }
        let height = min(lineHeight, bounds.height)
        let area = NSRect(
            x: 0, y: bounds.height - height, width: bounds.width, height: height)
        if let editor {
            let wanted = editor.fittingSize.height
            let tall = wanted > 0 ? min(wanted, height) : height
            editor.frame = NSRect(
                x: 0, y: area.midY - tall / 2, width: bounds.width, height: tall)
            return
        }
        hosted?.frame = area
        sign?.frame = area
        var inner = area.insetBy(dx: 2, dy: 0)
        if let bar, !bar.isHidden {
            let width = min(inner.width, kind == .text ? inner.width * 0.6 : 60)
            bar.frame = NSRect(
                x: kind == .amount ? inner.maxX - width : inner.minX, y: area.midY - 4,
                width: width, height: 8)
        }
        if let symbol, !symbol.isHidden {
            symbol.frame = NSRect(x: inner.minX, y: inner.minY, width: 14, height: inner.height)
            inner = NSRect(
                x: inner.minX + 17, y: inner.minY, width: max(0, inner.width - 17),
                height: inner.height)
        }
        layOutWords(in: inner)
    }

    private func layOutWords(in area: NSRect) {
        let wordsSize = words.intrinsicContentSize
        guard let quiet, !quiet.string.isEmpty else {
            words.frame = NSRect(
                x: area.minX, y: area.midY - wordsSize.height / 2, width: area.width,
                height: wordsSize.height)
            return
        }
        let quietSize = quiet.intrinsicContentSize
        if lines > 1 {
            let both = wordsSize.height + quietSize.height
            let start = area.midY - both / 2
            quiet.frame = NSRect(
                x: area.minX, y: start, width: area.width, height: quietSize.height)
            words.frame = NSRect(
                x: area.minX, y: quiet.frame.maxY, width: area.width, height: wordsSize.height)
            return
        }
        // Beside the words, on their baseline, in the room they leave.
        let first = min(ceil(wordsSize.width), area.width)
        let gap: CGFloat = 6
        let rest = area.width - first - gap
        let start = kind == .amount ? area.maxX - first : area.minX
        words.frame = NSRect(
            x: start, y: area.midY - wordsSize.height / 2, width: first, height: wordsSize.height)
        let drop = words.baselineOffsetFromBottom - quiet.baselineOffsetFromBottom
        quiet.frame = NSRect(
            x: kind == .amount ? area.minX : start + first + gap,
            y: words.frame.minY + drop,
            width: max(0, rest), height: quietSize.height)
        // Half a figure reads as another one.
        quiet.isHidden = kind == .amount && rest < quietSize.width
    }
}

/// The grey bar of a row that is not read yet. No `NSBox`: a jump to rows that were not read makes
/// one for each cell on the screen at once, and making that many boxes shows in the scroll.
private final class TableBar: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override var wantsUpdateLayer: Bool { true }

    /// Also called when the appearance changes, so the colour is always the system's of the moment.
    override func updateLayer() {
        layer?.cornerRadius = 3
        layer?.backgroundColor = NSColor.quaternarySystemFill.cgColor
    }
}

/// The cell of the ⋯ column: a button on the selected row, nothing on the others.
final class TableMoreView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("table.more.cell")
    /// Made when the row is first selected, because most rows on their way past never are.
    private(set) var button: NSButton?
    var lineHeight: CGFloat = 0

    /// Opens the row's menu. VoiceOver reaches the cell before its row is selected and the button is
    /// there, so the cell is a button to it.
    var onPress: (() -> Void)?

    override func accessibilityLabel() -> String? { onPress == nil ? nil : "More Actions" }

    override func accessibilityPerformPress() -> Bool {
        guard let onPress else { return false }
        onPress()
        return true
    }

    func show(_ on: Bool, target: AnyObject, action: Selector) {
        guard on || button != nil else { return }
        let button = button ?? makeButton()
        button.target = target
        button.action = action
        button.isHidden = !on
    }

    private func makeButton() -> NSButton {
        let button = NSButton(title: "", target: nil, action: nil)
        button.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil)
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.refusesFirstResponder = true
        button.toolTip = "More Actions"
        button.setAccessibilityLabel("More Actions")
        addSubview(button)
        self.button = button
        applyColor()
        needsLayout = true
        return button
    }

    override func layout() {
        super.layout()
        let height = min(lineHeight, bounds.height)
        button?.frame = NSRect(
            x: 0, y: bounds.height - height, width: bounds.width, height: height)
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyColor() }
    }

    private func applyColor() {
        button?.contentTintColor =
            backgroundStyle == .emphasized
            ? .alternateSelectedControlTextColor : .secondaryLabelColor
    }
}
