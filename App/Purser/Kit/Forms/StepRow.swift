import SwiftUI

/// One step of a task in several steps, in the list at the window's left.
struct StepRow: View {
    enum Place { case done, current, skipped, ahead }

    let title: String
    let place: Place
    /// What is left in it, and how VoiceOver says that.
    var detail: String?
    var spokenDetail: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .fontWeight(place == .current ? .semibold : .regular)
                    .foregroundStyle(place == .current || place == .done ? .primary : .secondary)
                if let detail {
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(
            [title, spoken, spokenDetail ?? detail].compactMap(\.self).joined(separator: ", "))
    }

    private var symbol: String {
        switch place {
        case .done: "checkmark.circle.fill"
        case .current: "circle.inset.filled"
        case .skipped: "minus.circle"
        case .ahead: "circle"
        }
    }

    private var color: Color {
        switch place {
        case .done: .readableGreen
        case .current: .accentColor
        case .skipped, .ahead: Color(nsColor: .tertiaryLabelColor)
        }
    }

    private var spoken: String? {
        switch place {
        case .done: "done"
        case .current: "current step"
        case .skipped: "skipped"
        case .ahead: nil
        }
    }
}
