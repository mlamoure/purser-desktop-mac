import AppKit
import SwiftUI

/// Radio buttons that the keyboard reaches whatever Keyboard Navigation is set to, and also while
/// none is chosen: the system's group has no place for the keyboard then.
struct RadioList: NSViewRepresentable {
    let label: String
    let titles: [String]
    let chosen: Int?
    let choose: (Int) -> Void

    func makeNSView(context: Context) -> RadioStack { RadioStack() }

    func updateNSView(_ stack: RadioStack, context: Context) {
        stack.onChoose = choose
        stack.show(titles, chosen: chosen, isEnabled: context.environment.isEnabled)
        stack.setAccessibilityLabel(label)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: RadioStack, context: Context) -> CGSize?
    {
        nsView.fittingSize
    }
}

final class RadioStack: NSStackView {
    var onChoose: (Int) -> Void = { _ in }
    private var buttons: [RadioChoice] = []

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 4
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    fileprivate func show(_ titles: [String], chosen: Int?, isEnabled: Bool) {
        if buttons.map(\.title) != titles {
            for button in buttons { button.removeFromSuperview() }
            buttons = titles.enumerated().map { index, title in
                let button = RadioChoice(
                    radioButtonWithTitle: title, target: self, action: #selector(press))
                button.tag = index
                button.onStep = { [weak self] in self?.step(from: index, by: $0) }
                addArrangedSubview(button)
                return button
            }
        }
        for button in buttons {
            button.state = button.tag == chosen ? .on : .off
            button.isEnabled = isEnabled
        }
    }

    @objc private func press(_ button: NSButton) { onChoose(button.tag) }

    private func step(from index: Int, by step: Int) {
        let next = min(max(index + step, 0), buttons.count - 1)
        window?.makeFirstResponder(buttons[next])
        onChoose(next)
    }
}

/// A radio button whose arrow keys choose in its group.
final class RadioChoice: NSButton {
    var onStep: (Int) -> Void = { _ in }

    override var acceptsFirstResponder: Bool { isEnabled }

    override func keyDown(with event: NSEvent) {
        switch event.specialKey {
        case .upArrow?, .leftArrow?: onStep(-1)
        case .downArrow?, .rightArrow?: onStep(1)
        default: super.keyDown(with: event)
        }
    }
}
