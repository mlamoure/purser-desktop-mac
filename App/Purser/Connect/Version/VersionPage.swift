import AppKit
import PurserKit
import SwiftUI

/// Which side needs an update, with both releases. The sign-in stays as it is.
struct VersionPage: View {
    let problem: VersionProblem
    let server: String

    var body: some View {
        ConnectHeading(ConnectWords.versions(problem))
        ConnectNote(problem.sentence, isProblem: true).accessibilityIdentifier("connect.problem")
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
            row("Purser for Mac:", problem.app, id: "version.app")
            row("\(server):", problem.server ?? "Unknown", id: "version.server")
        }
    }

    private func row(_ name: String, _ version: String, id: String) -> some View {
        GridRow {
            Text(verbatim: name).foregroundStyle(.secondary)
                .gridColumnAlignment(.trailing)
                .accessibilityHidden(true)
            Text(verbatim: version).textSelection(.enabled)
                .accessibilityLabel(Text(verbatim: "\(name) \(version)"))
                .accessibilityIdentifier(id)
        }
    }
}

/// Opens the downloads in the browser: the app is updated by hand.
struct DownloadsButton: View {
    var body: some View {
        Button("Open the Downloads Page") { NSWorkspace.shared.open(PurserLinks.downloads) }
            .accessibilityIdentifier("version.downloads")
    }
}
