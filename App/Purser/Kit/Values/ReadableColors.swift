import AppKit
import SwiftUI

/// The system's red, orange and green for words and small signs.
///
/// On a white page the system's own are made for areas: its orange and green reach a little over 2:1
/// there and its red 3.6:1, where small text needs 4.5:1. They are mixed with black, or in dark with
/// white, until they reach it on the harder of two alternating rows. Where the system's own do, they
/// are as they are.
extension NSColor {
    static let readableRed = NSColor.systemRed.readable(on: stripe)
    static let readableOrange = NSColor.systemOrange.readable(on: stripe)
    static let readableGreen = NSColor.systemGreen.readable(on: stripe)
    /// The agent's colour, on its own pale tint too.
    static let readableIndigo = NSColor.systemIndigo.onGreyRow
    static let redOnGrey = NSColor.readableRed.onGreyRow

    /// The second of two alternating rows. The system has it see-through.
    static let stripe = NSColor(name: nil) { appearance in
        var found = NSColor.controlBackgroundColor
        appearance.performAsCurrentDrawingAppearance {
            found = NSColor.alternatingContentBackgroundColors.last?.over(found) ?? found
        }
        return found
    }

    /// Secondary text on what is darker than a page: a grey row, and the sidebar, whose material
    /// takes on the colours behind the window. The system's own reaches 3.7:1 and 3.2:1 there, and in
    /// dark 3.6:1 in the sidebar's rows, which draw it fainter than it is. With Increase Contrast the
    /// system's is strong enough.
    static let readableQuiet = NSColor(name: nil) { appearance in
        guard !increasesContrast else { return .secondaryLabelColor }
        let isLight = appearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
        return isLight ? .black.withAlphaComponent(0.65) : .white.withAlphaComponent(0.6)
    }

    /// An appearance does not tell: asked for by name, those of Increase Contrast are the plain ones.
    private static var increasesContrast: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }

    /// The quieter words on the colour of the selection. Increase Contrast makes them full: in dark the
    /// system then draws the selection lighter.
    static let quietOnSelection = NSColor(name: nil) { _ in
        .alternateSelectedControlTextColor.withAlphaComponent(increasesContrast ? 1 : 0.8)
    }

    /// The colour for words on a selected row that does not have the keyboard. Its grey is darker than
    /// a page in light and lighter than one in dark, so the colour goes further from it.
    var onGreyRow: NSColor { readable(on: .unemphasizedSelectedContentBackgroundColor) }

    /// This colour, as far from the ground as small words need.
    private func readable(on ground: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            var found = self
            appearance.performAsCurrentDrawingAppearance {
                let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                let solid = self.over(ground)
                for part in stride(from: 0, through: 0.8, by: 0.05) {
                    found = solid.blended(withFraction: part, of: isDark ? .white : .black) ?? self
                    if found.contrast(with: ground) >= 4.6 { break }
                }
            }
            return found
        }
    }

    /// What a see-through colour looks like there, in the current appearance.
    private func over(_ ground: NSColor) -> NSColor {
        guard let ink = usingColorSpace(.sRGB), ink.alphaComponent < 1 else { return self }
        return ground.usingColorSpace(.sRGB)?.blended(
            withFraction: ink.alphaComponent, of: ink.withAlphaComponent(1)) ?? self
    }

    /// The contrast of two opaque colours, as WCAG 2 works it out.
    func contrast(with other: NSColor) -> Double {
        func light(_ color: NSColor) -> Double {
            guard let color = color.usingColorSpace(.sRGB) else { return 0 }
            func linear(_ part: CGFloat) -> Double {
                part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(color.redComponent) + 0.7152 * linear(color.greenComponent)
                + 0.0722 * linear(color.blueComponent)
        }
        let one = light(self)
        let two = light(other)
        return (max(one, two) + 0.05) / (min(one, two) + 0.05)
    }
}

extension ShapeStyle where Self == Color {
    static var readableRed: Color { Color(nsColor: .readableRed) }
    static var readableOrange: Color { Color(nsColor: .readableOrange) }
    static var readableGreen: Color { Color(nsColor: .readableGreen) }
    static var readableIndigo: Color { Color(nsColor: .readableIndigo) }
    static var readableQuiet: Color { Color(nsColor: .readableQuiet) }
}

extension EnvironmentValues {
    /// The red that can be read on what a view stands on.
    @Entry var redWords: Color = .readableRed
}
