import SwiftUI

extension View {
    /// VoiceOver reads the texts in here as one. A label and its figure say nothing apart.
    ///
    /// Combined texts that can be selected have no role on macOS 26, so it is given here.
    func readAsOneText() -> some View {
        accessibilityElement(children: .combine).accessibilityAddTraits(.isStaticText)
    }
}
