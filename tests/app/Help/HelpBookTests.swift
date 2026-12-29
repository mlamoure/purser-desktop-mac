import AppKit
import Testing

/// Purser Help against the app it is about, read from the book's own pages.
@MainActor @Suite struct HelpBookTests {
    private static let root = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../../..").standardized
    private static let book = root.appending(path: "App/Purser/Help/Purser.help/Contents")
    private static let pages = book.appending(path: "Resources/en.lproj")

    private static func text(_ path: String) throws -> String {
        try String(contentsOf: pages.appending(path: path), encoding: .utf8)  // local file
    }

    private static func plist(_ file: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: file)  // local file
        let value = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try #require(value as? [String: Any])
    }

    @Test(arguments: HelpTopic.allCases)
    func everyTopicHasItsPage(topic: HelpTopic) throws {
        let page = try Self.text(topic.page)
        #expect(page.contains("<title>\(topic.title)</title>"))
        #expect(page.contains(#"<h1><a name="\#(topic.rawValue)"></a>\#(topic.title)</h1>"#))
        #expect(page.contains(#"<meta name="description" content=""#))
        let link = #"<a href="pages/\#(topic.rawValue).html">\#(topic.title)</a>"#
        #expect(try Self.text("index.html").contains(link))
    }

    @Test func noPageIsLeftOver() throws {
        let files = try FileManager.default.contentsOfDirectory(
            atPath: Self.pages.appending(path: "pages").path)
        #expect(Set(files) == Set(HelpTopic.allCases.map { "\($0.rawValue).html" }))
    }

    @Test func theAppNamesTheBook() throws {
        let app = try Self.plist(Self.root.appending(path: "App/Config/Info.plist"))
        let book = try Self.plist(Self.book.appending(path: "Info.plist"))
        #expect(app["CFBundleHelpBookFolder"] as? String == "Purser.help")
        #expect(app["CFBundleHelpBookName"] as? String == HelpTopic.book)
        #expect(book["CFBundleIdentifier"] as? String == HelpTopic.book)
        #expect(book["HPDBookAccessPath"] as? String == "index.html")
        // The search that needs a network is the one with this key.
        #expect(book["HPDBookRemoteURL"] == nil)
    }

    /// What Purser on the web calls it finds the page that says where it is here.
    @Test(arguments: [
        (HelpTopic.settings, "Signed-in devices"), (.settings, "Your account"),
        (.settings, "Audit log"), (.connect, "Signed-in devices"), (.investments, "Add asset"),
    ])
    func aPageIsFoundByTheWebsName(topic: HelpTopic, name: String) throws {
        let page = try Self.text("pages/\(topic.rawValue).html")
        let keywords = try #require(page.firstMatch(of: #/<meta name="keywords" content="(.+?)">/#))
        #expect(keywords.1.components(separatedBy: ", ").contains(name.lowercased()))
        let body = try #require(page.components(separatedBy: "<body>").last)
        #expect(body.contains(name))
    }

    /// A new server is set up from a Mac alone, and one that was reinstalled is paired again.
    @Test func connectingSaysBothWaysToALink() throws {
        let page = try Self.text("pages/connect.html")
        let parts = page.components(separatedBy: "<h2>")
        for title in ["Set up a new server", "If the server's identity changed"] {
            #expect(parts.contains { $0.hasPrefix(title) }, "\(title)")
        }
        #expect(parts[0].contains("Connect a device"))
        #expect(parts[0].contains(ConnectWords.linkCommand))
        #expect(
            parts.first { $0.hasPrefix("Set up a new server") }?
                .contains("purser admin connect-link") == true)
    }

    /// The browser does not know Purser's own certificate, and nobody goes past its warning.
    @Test func connectingSaysToStopAtACertificateWarning() throws {
        let parts = try Self.text("pages/connect.html").components(separatedBy: "<h2>")
        #expect(parts[0].contains("certificate warning, stop there"))
        let part = try #require(
            parts.first { $0.hasPrefix("If your server uses Purser's own certificate") })
        for words in ["do not go past it", "trusted HTTPS address", ConnectWords.trustedAddress] {
            #expect(part.contains(words), "\(words)")
        }
    }

    /// It has to read the same without a network.
    @Test func nothingIsLoadedFromElsewhere() throws {
        for path in ["index.html", "style.css"] + HelpTopic.allCases.map({ "pages/\($0).html" }) {
            let name = path.replacingOccurrences(of: "importing", with: "import")
            let text = try Self.text(name)
            for sign in ["://", "<script", "<img", "<iframe", "@import", "url("] {
                #expect(!text.contains(sign), "\(name): \(sign)")
            }
        }
    }

    /// Every command a page names is in the menu bar, there and under those keys.
    @Test(arguments: HelpTopic.allCases)
    func everyCommandItNamesIsInTheMenuBar(topic: HelpTopic) throws {
        let page = try Self.text("pages/\(topic.rawValue).html")
            .replacingOccurrences(of: "&amp;", with: "&")
        let bar = MainMenu.make()
        let pattern = #/<span class="menu">(.+?)</span>(?: \(<kbd>(.+?)</kbd>\))?/#
        for match in page.matches(of: pattern) {
            let path = match.1.components(separatedBy: " › ")
            let item = Self.item(path, in: bar)
            #expect(item != nil, "\(match.1)")
            if let keys = match.2, let item {
                let shortcut = Shortcut(String(keys))
                #expect(item.keyEquivalent == shortcut.key, "\(match.1) \(keys)")
                #expect(item.keyEquivalentModifierMask == shortcut.modifiers, "\(match.1) \(keys)")
            }
        }
        // No key stands without the command it is for.
        let keys = page.matches(of: #/<kbd>/#).count
        #expect(keys == page.matches(of: pattern).filter { $0.2 != nil }.count)
    }

    private static func item(_ path: [String], in menu: NSMenu) -> NSMenuItem? {
        var menu: NSMenu? = menu
        var found: NSMenuItem?
        for title in path {
            found = menu?.items.first { item in
                let id = item.identifier.flatMap { CommandID(rawValue: $0.rawValue) }
                let command = id.flatMap { CommandTable.commands[$0] }
                return item.title == title || command.map(ShortcutList.title) == title
            }
            menu = found?.submenu
        }
        return found
    }
}
