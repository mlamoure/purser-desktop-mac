import SwiftUI

// What the two sheets with lists to tick share: Reconcile and Match Split Entries.

/// A row's box. The row says what ticking means. A hidden title is the name already: an accessibility
/// label beside it is said after it.
struct TickBox: View {
    let label: String
    let isOn: Bool
    let set: (Bool) -> Void

    var body: some View {
        Toggle(label, isOn: Binding(get: { isOn }, set: set))
            .toggleStyle(.checkbox)
            .labelsHidden()
    }
}

/// The box of a whole list: on, off, or mixed. A click on a mixed one ticks the rest.
struct AllToggle: View {
    /// Nil when only some are.
    let allTicked: Bool?
    let set: (Bool) -> Void

    struct Part: Hashable {
        var isOn: Bool
    }

    /// Two boxes in one: both on, both off, or mixed.
    var parts: Binding<[Part]> {
        Binding {
            [Part(isOn: allTicked != false), Part(isOn: allTicked == true)]
        } set: { _ in
            // The parts are written one after the other, so what they say in between is no answer.
            // Each of the writes asks for the same.
            set(allTicked != true)
        }
    }

    var body: some View {
        // The form's own style would take the word away from its box, and a click on it did nothing.
        Toggle("All", sources: parts, isOn: \.isOn).toggleStyle(.checkbox)
            .labeledContentStyle(.automatic)
    }
}

extension View {
    /// Does something on Space in a list, before the list itself takes the key.
    func onSpace(_ action: @escaping () -> Bool) -> some View {
        onKeyPress(.space) { action() ? .handled : .ignored }
    }
}
