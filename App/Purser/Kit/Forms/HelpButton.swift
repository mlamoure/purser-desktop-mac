import AppKit
import Carbon.Help
import SwiftUI

/// The topics of Purser Help. Each is a page of the help book (App/Purser/Help/Purser.help) with
/// the topic's title, and its raw value is the page's name and its anchor.
enum HelpTopic: String, CaseIterable {
    case connect, register, splits, matches, bills, budgets, investments
    case importing = "import"
    case export, agent, settings, keyboard, troubleshooting

    var title: String {
        switch self {
        case .connect: "Connect to your server"
        case .register: "Work in the register"
        case .splits: "Split a transaction"
        case .matches: "Matches and transfers"
        case .bills: "Bills and income"
        case .budgets: "Budgets"
        case .investments: "Investments"
        case .importing: "Import transactions"
        case .export: "Export and print"
        case .agent: "Work with your agent"
        case .settings: "Find a setting"
        case .keyboard: "Use the keyboard"
        case .troubleshooting: "If something goes wrong"
        }
    }

    /// The book's identifier, as both Info.plist files have it.
    static let book = "io.github.mlamoure.Purser.help"

    /// The topic's file in the book.
    var page: String { "pages/\(rawValue).html" }

    /// Opens the topic in the Mac's help viewer. The book is in the app, so this needs no network.
    /// By its file and not by its anchor: an anchor is looked up in the book's index, which macOS
    /// has not read yet on a new Mac, where the Connect window's button is the first one pressed.
    @MainActor func open() {
        if AHGotoPage(Self.book as CFString, page as CFString, nil) != noErr {
            NSHelpManager.shared.openHelpAnchor(rawValue, inBook: Self.book)
        }
    }
}

/// The system's round help button, for a sheet that has a topic.
struct HelpButton: View {
    let topic: HelpTopic

    var body: some View {
        HelpLink { topic.open() }
            .accessibilityLabel("Help")
            .help(topic.title)
    }
}

extension EnvironmentValues {
    /// What the help button of a `FormSheet` opens. Without one it has no help button.
    @Entry var helpTopic: HelpTopic?
}

extension View {
    func helpTopic(_ topic: HelpTopic) -> some View { environment(\.helpTopic, topic) }
}
