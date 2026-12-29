import AppKit
import Testing

/// The accent is under white text (a selected row, a pressed segment) and on the window itself (an
/// icon, a link), so in every appearance it has to stand out from both.
@Suite struct AccentColorTests {
    private struct Asset: Decodable {
        struct Entry: Decodable {
            struct Color: Decodable { let components: [String: String] }
            struct Appearance: Decodable { let value: String }
            let color: Color
            let appearances: [Appearance]?
        }
        let colors: [Entry]
    }

    private static let appearances: [(name: NSAppearance.Name, values: Set<String>)] = [
        (.aqua, []), (.darkAqua, ["dark"]), (.accessibilityHighContrastAqua, ["high"]),
        (.accessibilityHighContrastDarkAqua, ["dark", "high"]),
    ]

    @Test func itStandsOutFromWhiteTextAndFromTheWindow() throws {
        let colors = try accents()
        #expect(colors.count == Self.appearances.count)
        for (name, values) in Self.appearances {
            let accent = try #require(colors[values], "\(name.rawValue)")
            let window = try luminance(ofWindowIn: name)
            // macOS 26 draws a selected row in dark lighter than the asset: #309258, at 3.9 here,
            // came out at 2.7, and #2A8650, at 4.5, at 3.1.
            // With Increase Contrast macOS 27 draws it as it is, where it is darker without.
            let needed = values.contains("dark") ? 4.4 : 3
            #expect(contrast(accent, 1) >= needed, "white text, \(name.rawValue)")
            #expect(contrast(accent, window) >= 3, "on the window, \(name.rawValue)")
        }
    }

    /// In dark it cannot go further from both white text and the window. Text needs more than an icon.
    @Test func increasedContrastIncreasesIt() throws {
        let colors = try accents()
        for (name, values) in Self.appearances.prefix(2) {
            let plain = try #require(colors[values])
            let high = try #require(colors[values.union(["high"])])
            #expect(contrast(high, 1) > contrast(plain, 1), "\(name.rawValue)")
        }
    }

    // MARK: Helpers

    /// The luminance of each colour in the catalogue, by the appearance it is for.
    private func accents() throws -> [Set<String>: Double] {
        let root = URL(filePath: #filePath)
            .deletingLastPathComponent().appending(path: "../../..").standardized
        let file = root.appending(
            path: "App/Purser/Resources/Assets.xcassets/AccentColor.colorset/Contents.json")
        let asset = try JSONDecoder().decode(
            Asset.self, from: Data(contentsOf: file))  // local file
        var found: [Set<String>: Double] = [:]
        for entry in asset.colors {
            let parts = try ["red", "green", "blue"].map { name in
                let text = try #require(entry.color.components[name])
                return Double(try #require(Int(text.dropFirst(2), radix: 16))) / 255
            }
            found[Set((entry.appearances ?? []).map(\.value))] = luminance(parts)
        }
        return found
    }

    private func luminance(ofWindowIn name: NSAppearance.Name) throws -> Double {
        var color: NSColor?
        try #require(NSAppearance(named: name)).performAsCurrentDrawingAppearance {
            color = NSColor.windowBackgroundColor.usingColorSpace(.sRGB)
        }
        let window = try #require(color)
        return luminance([window.redComponent, window.greenComponent, window.blueComponent])
    }

    /// WCAG 2's relative luminance.
    private func luminance(_ parts: [Double]) -> Double {
        let linear = parts.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }

    private func contrast(_ a: Double, _ b: Double) -> Double {
        (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}
