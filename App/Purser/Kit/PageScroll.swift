import SwiftUI

/// Where a SwiftUI page is scrolled to, for its window to restore. Not observed: scrolling draws
/// nothing anew.
@MainActor final class PageScroll {
    /// Where a restored page starts, until it has been there.
    var start: CGFloat?
    var y: CGFloat = 0
    var onEnd: () -> Void = {}

    /// What to save: a window can close before the page has been there.
    var saved: CGFloat { start ?? y }
}

extension View {
    /// For a page's `ScrollView`. `hasRead` when all it shows is there.
    func remembers(_ scroll: PageScroll, hasRead: Bool) -> some View {
        modifier(RemembersScroll(scroll: scroll, hasRead: hasRead))
    }
}

private struct RemembersScroll: ViewModifier {
    let scroll: PageScroll
    let hasRead: Bool
    @State private var position = ScrollPosition(edge: .top)
    /// The page's height and that of the window's part of it.
    private struct Room: Equatable {
        var page: CGFloat
        var shown: CGFloat
    }
    @State private var room = Room(page: 0, shown: 0)

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGFloat.self) {
                $0.contentOffset.y + $0.contentInsets.top
            } action: { _, y in
                scroll.y = y
                arrive()
            }
            .onScrollGeometryChange(for: Room.self) {
                Room(
                    page: $0.contentSize.height + $0.contentInsets.top + $0.contentInsets.bottom,
                    shown: $0.containerSize.height)
            } action: { _, new in
                room = new
                goBack()
            }
            .onChange(of: hasRead) { goBack() }
            .onScrollPhaseChange { _, phase in
                if phase == .interacting { scroll.start = nil }
                if phase == .idle { scroll.onEnd() }
            }
    }

    /// The parts above have to be read before there is a place to go back to. A page that is
    /// shorter now goes to its end.
    private func goBack() {
        guard let start = scroll.start, room.page > 0 else { return }
        if start > 0 { position.scrollTo(y: min(start, end)) }
        arrive()
    }

    private var end: CGFloat { max(0, room.page - room.shown) }

    /// Done only once the page is there: a scroll asked for while its parts are still laid out can
    /// come to nothing, and the next change of its height asks again.
    private func arrive() {
        guard let start = scroll.start, hasRead, start <= end, abs(scroll.y - start) < 1 else {
            return
        }
        scroll.start = nil
    }
}
