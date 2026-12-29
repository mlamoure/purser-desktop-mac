import AppKit
import Testing

@testable import PurserKit

/// Increase Contrast cannot be tried here: its appearances give the plain colours unless the Mac has the
/// setting. `scripts/capture --audit --setting contrast` measures them.
@MainActor @Suite struct ReadableColorsTests {
    /// The contrast of two opaque colours, as WCAG 2 works it out.
    private func contrast(_ one: NSColor, _ other: NSColor) -> Double {
        func light(_ color: NSColor) -> Double {
            let color = color.usingColorSpace(.sRGB)!
            func linear(_ part: CGFloat) -> Double {
                part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(color.redComponent) + 0.7152 * linear(color.greenComponent)
                + 0.0722 * linear(color.blueComponent)
        }
        let both = [light(one), light(other)].sorted()
        return (both[1] + 0.05) / (both[0] + 0.05)
    }

    /// On a page and on the second of two alternating rows, in light and in dark.
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func smallWordsCanBeRead(_ name: NSAppearance.Name) {
        NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
            for color in [NSColor.readableRed, .readableOrange, .readableGreen] {
                #expect(contrast(color, .textBackgroundColor) >= 4.5)
                #expect(contrast(color, .stripe) >= 4.5)
            }
        }
    }

    /// The grey of an open row, and the sidebar's material on a bright desktop; in dark the
    /// sidebar's own and the lightest that a selected row has.
    @Test(arguments: [(NSAppearance.Name.aqua, [0.86, 0.9]), (.darkAqua, [0.16, 0.28])])
    func quietWordsCanBeReadOnGrey(_ name: NSAppearance.Name, _ grounds: [Double]) {
        NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
            for white in grounds {
                let ground = NSColor(srgbRed: white, green: white, blue: white, alpha: 1)
                let quiet = NSColor.readableQuiet.usingColorSpace(.sRGB)!
                let ink = ground.blended(
                    withFraction: quiet.alphaComponent, of: quiet.withAlphaComponent(1))!
                #expect(contrast(ink, ground) >= 4.5)
            }
        }
    }

    /// A selected row without the keyboard.
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func colouredWordsCanBeReadOnAGreyRow(_ name: NSAppearance.Name) {
        NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
            let ground = NSColor.unemphasizedSelectedContentBackgroundColor
            for color in [
                NSColor.readableRed, .readableOrange, .readableGreen, .secondaryLabelColor,
            ] {
                #expect(contrast(color.onGreyRow, ground) >= 4.5)
            }
            #expect(contrast(.redOnGrey, ground) >= 4.5)
        }
    }

    /// A cell hears of the accent colour under its row and not of the grey.
    @Test func aCellFollowsItsRowsGrey() {
        let row = TableRowView()
        let cell = TableCellView()
        cell.show(
            CellContent("-$12.00", color: .readableRed), kind: .amount, isBold: false,
            lines: 1, lineHeight: 16, signTarget: nil)
        row.addSubview(cell)
        #expect(cell.wordColor == .readableRed)
        row.isSelected = true
        let onGrey = cell.wordColor
        NSAppearance(named: .aqua)!.performAsCurrentDrawingAppearance {
            #expect(contrast(onGrey, .unemphasizedSelectedContentBackgroundColor) >= 4.5)
        }
        row.isSelected = false
        #expect(cell.wordColor == .readableRed)
    }

    /// The agent's words, on the tint its chips have over the pane.
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func theAgentsWordsCanBeReadOnItsTint(_ name: NSAppearance.Name) {
        NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
            let pane = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
                .blended(withFraction: name == .aqua ? 0.07 : 0.82, of: .black)!
            let tint = pane.blended(withFraction: 0.14, of: .systemIndigo)!
            #expect(contrast(.readableIndigo, tint) >= 4.5)
        }
    }

    @Test func whatCanBeReadIsTheSystemsOwn() {
        NSAppearance(named: .darkAqua)!.performAsCurrentDrawingAppearance {
            #expect(contrast(.readableGreen, .systemGreen) < 1.01)
            #expect(contrast(.readableOrange, .systemOrange) < 1.01)
        }
    }
}
