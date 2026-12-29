import AppKit
import PurserKit
import SwiftUI

/// Addresses the app names. It opens one only in the person's browser, and only at their click.
enum PurserLinks {
    static let licence = URL(string: "https://polyformproject.org/licenses/noncommercial/1.0.0")!
    /// Purser for Mac's own repository: its source, its downloads and its problems.
    static let source = URL(string: "https://github.com/mlamoure/purser-desktop-mac")!
    static let problems = source.appending(path: "issues")
    static let downloads = source.appending(path: "releases")
}

/// About Purser: the versions, the licence, and where the source and the notices are.
struct AboutView: View {
    let session: AppSession

    static let title = "About Purser"
    static let copyright =
        Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String ?? ""

    static func server(_ version: String?) -> String {
        version.map { "Server version \($0)" } ?? "Server version not known: not connected"
    }

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 112, height: 112)
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text("Purser").font(.title.bold()).accessibilityAddTraits(.isHeader)
                Text("Version \(AppVersion.current)").accessibilityIdentifier("about.version")
                Text(Self.server(session.serverVersion))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("about.server")
            }
            .textSelection(.enabled)
            HStack(spacing: 4) {
                Text("Licensed under the")
                Link("PolyForm Noncommercial 1.0.0", destination: PurserLinks.licence)
            }
            HStack {
                Button("Source Code") { NSWorkspace.shared.open(PurserLinks.source) }
                Button("Third-Party Notices") { NoticesView.show() }
            }
            Text(Self.copyright).font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(EdgeInsets(top: 8, leading: 32, bottom: 24, trailing: 32))
        .frame(width: 380)
        // The version was read at the sign-in, and the server may have been updated since.
        .task { await session.readServerVersion() }
    }

    static func show(_ session: AppSession) {
        SmallWindow.show("about", title: title) { AboutView(session: session) }
    }
}
