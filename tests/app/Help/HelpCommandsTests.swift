import AppKit
import PurserKit
import SwiftUI
import Testing

@MainActor @Suite struct HelpCommandsTests {
    /// The commands of the Purser and the Help menu.
    private static let commands: [CommandID] = CommandTable.menus
        .filter { ["Purser", "Help"].contains($0.title) }.flatMap(\.entries)
        .compactMap { if case .command(let command) = $0 { command.id } else { nil } }

    @Test func eachWorksOrSaysWhyNot() {
        #expect(Self.commands.count == 10)
        // Those need a server, and the app performs them itself.
        let app: Set<CommandID> = [.connectToServer, .settings, .signOut]
        for command in Self.commands where !HelpCommands.canPerform(command) {
            if command == .connectToServer { continue }
            #expect(HelpCommands.reason(command, isSignedIn: false) != nil, "\(command)")
            if !app.contains(command) {
                #expect(HelpCommands.reason(command, isSignedIn: true) != nil, "\(command)")
            }
        }
        #expect(HelpCommands.reason(.settings, isSignedIn: true) == nil)
    }

    @Test func aSheetWithATopicHasAHelpButton() async {
        Spoken.start()
        func labels(_ topic: HelpTopic?) -> [String] {
            let sheet = FormSheet(title: "Void", action: "Void", save: {}) { Text("Note") }
                .environment(\.helpTopic, topic)
            let view = NSHostingView(rootView: sheet)
            view.frame.size = view.fittingSize
            view.layoutSubtreeIfNeeded()
            return Spoken.all(in: view).map(\.label)
        }
        #expect(await happens { labels(.register).contains("Help") })
        #expect(!labels(nil).contains("Help"))
    }

    @Test func theNotesOfAReleaseAreRead() throws {
        let notes = ReleaseNotes.all(
            in: "ignored\n# 2.0\n\nWords.\n- One.\n- Two.\n# 1.0\n- Old.\n")
        #expect(
            notes == [
                ReleaseNotes(version: "2.0", paragraphs: ["Words."], items: ["One.", "Two."]),
                ReleaseNotes(version: "1.0", items: ["Old."]),
            ])
        let root = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../..").standardized
        let file = root.appending(path: "App/Purser/Help/WhatsNew.md")
        let all = ReleaseNotes.all(in: try String(contentsOf: file, encoding: .utf8))  // local file
        #expect(!all.isEmpty)
        for notes in all { #expect(!notes.paragraphs.isEmpty || !notes.items.isEmpty) }
        #expect(Set(all.map(\.version)).count == all.count)
    }

    @Test func aboutNamesTheServerTheLicenceAndTheSource() async {
        #expect(AboutView.server("2027.1.0") == "Server version 2027.1.0")
        Spoken.start()
        let session = AppSession(household: SyntheticBackend())
        let view = NSHostingView(rootView: AboutView(session: session))
        view.frame.size = view.fittingSize
        view.layoutSubtreeIfNeeded()
        let wanted: Set = [
            "Purser", "PolyForm Noncommercial 1.0.0", "Source Code", "Third-Party Notices",
        ]
        let all = await happens { wanted.isSubset(of: Spoken.all(in: view).map(\.label)) }
        #expect(all, "\(Spoken.all(in: view).map(\.label))")
        #expect(PurserLinks.licence.absoluteString.hasSuffix("/licenses/noncommercial/1.0.0"))
    }

    /// The Mac app's own repository, not the server's.
    @Test func theLinksLeadToThisAppsRepository() {
        let repository = "https://github.com/mlamoure/purser-desktop-mac"
        #expect(PurserLinks.source.absoluteString == repository)
        #expect(PurserLinks.problems.absoluteString == "\(repository)/issues")
        #expect(PurserLinks.downloads.absoluteString == "\(repository)/releases")
    }
}
