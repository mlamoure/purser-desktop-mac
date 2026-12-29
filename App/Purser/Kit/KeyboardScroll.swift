import SwiftUI

extension View {
    /// For a `ScrollView` in a sheet or popover that has only words to read. Nothing inside it takes
    /// the keyboard, so without this only a pointer could reach its end. Tab goes to it while there
    /// is more than fits, and the keys that scroll a page scroll it.
    func scrollsWithKeys() -> some View { modifier(KeyboardScroll()) }
}

private struct KeyboardScroll: ViewModifier {
    private struct Room: Equatable {
        var y: CGFloat = 0
        var end: CGFloat = 0
        var shown: CGFloat = 0
    }
    @State private var position = ScrollPosition(edge: .top)
    @State private var room = Room()

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: Room.self) {
                Room(
                    y: $0.contentOffset.y,
                    end: max(0, $0.contentSize.height - $0.containerSize.height),
                    shown: $0.containerSize.height)
            } action: { _, new in
                room = new
            }
            .focusable(room.end > 1)
            .onKeyPress(phases: [.down, .repeat], action: press)
    }

    private func press(_ press: KeyPress) -> KeyPress.Result {
        // Those are commands.
        guard press.modifiers.isDisjoint(with: [.command, .option, .control]) else {
            return .ignored
        }
        // A little of the last page stays in sight.
        let page = max(room.shown - 24, 24)
        let y: CGFloat? =
            switch press.key {
            case .downArrow: room.y + 24
            case .upArrow: room.y - 24
            case .pageDown: room.y + page
            case .pageUp: room.y - page
            case .space: room.y + (press.modifiers.contains(.shift) ? -page : page)
            case .home: 0
            case .end: room.end
            default: nil
            }
        guard let y else { return .ignored }
        position.scrollTo(y: min(max(y, 0), room.end))
        return .handled
    }
}
