import AppKit

/// In the save panel of a page with several tables: which one the file has.
final class ReportTablePicker: NSView {
    let choice = NSPopUpButton()

    init(_ titles: [String]) {
        super.init(frame: .zero)
        choice.addItems(withTitles: titles)
        choice.setAccessibilityLabel("Table")
        let row = NSStackView(views: [NSTextField(labelWithString: "Table:"), choice])
        row.alignment = .firstBaseline
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            row.centerXAnchor.constraint(equalTo: centerXAnchor),
            row.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 20),
        ])
        setFrameSize(fittingSize)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }
}
