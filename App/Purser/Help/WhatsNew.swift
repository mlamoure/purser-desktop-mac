import PurserKit
import SwiftUI

/// The notes of one release, as WhatsNew.md has them: a heading with the version, then paragraphs
/// and "- " items, a line each.
struct ReleaseNotes: Equatable {
    let version: String
    var paragraphs: [String] = []
    var items: [String] = []

    static func all(in text: String) -> [ReleaseNotes] {
        var found: [ReleaseNotes] = []
        for line in text.split(separator: "\n") {
            if line.hasPrefix("# ") {
                found.append(ReleaseNotes(version: String(line.dropFirst(2))))
            } else if found.isEmpty {
                continue
            } else if line.hasPrefix("- ") {
                found[found.count - 1].items.append(String(line.dropFirst(2)))
            } else {
                found[found.count - 1].paragraphs.append(String(line))
            }
        }
        return found
    }

    /// Those of the version that is running. Nil when the file says nothing about it.
    static let current: ReleaseNotes? = {
        guard let file = Bundle.main.url(forResource: "WhatsNew", withExtension: "md"),
            let text = try? String(contentsOf: file, encoding: .utf8)  // local file
        else { return nil }
        return all(in: text).first { $0.version == AppVersion.current }
    }()
}

struct WhatsNewView: View {
    let notes: ReleaseNotes

    static let title = "What's New"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("New in Purser \(notes.version)")
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                ForEach(notes.paragraphs, id: \.self) { Text($0) }
                ForEach(notes.items, id: \.self) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").accessibilityHidden(true).textSelection(.disabled)
                        Text(item)
                    }
                }
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollsWithKeys()
        .frame(minWidth: 360, minHeight: 200)
    }

    static func show(_ notes: ReleaseNotes) {
        SmallWindow.show("whats-new", title: title, size: NSSize(width: 480, height: 340)) {
            WhatsNewView(notes: notes)
        }
    }
}
