import AppKit
import Testing

@testable import PurserKit

/// Settings › Overview in the Settings window, which is never put on the screen.
@MainActor @Suite(.serialized) struct SettingsOverviewPaneTests {
    private func session(_ scene: SyntheticScene? = nil) async -> AppSession {
        let session = AppSession(
            connect: ConnectFlow(store: MemoryStore(), openURL: { _ in }),
            synthetic: SyntheticBackend(rows: 20, scene: scene), preferences: MemoryDefaults())
        session.start()
        for _ in 0..<500 where session.person == nil {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(session.person != nil)
        return session
    }

    @Test func itIsTheFirstPaneAndEveryPlaceHasAPane() async {
        for isAdministrator in [true, false] {
            let panes = SettingsRegistry.panes(forAdministrator: isAdministrator).map(\.id)
            #expect(panes.first == "overview")
            for place in SettingsSection.list(forAdministrator: isAdministrator) {
                #expect(panes.contains(place.pane), "\(place.name)")
            }
        }
    }

    /// What a row or a result opens is the pane, at its part.
    @Test func aPlaceOpensItsPart() async {
        let session = await session()
        let security = SecurityPane(session: session)
        security.land(on: "audit")
        #expect(security.segment == .audit)
        security.land(on: "security")
        #expect(security.segment == .security)

        let agents = AgentsAPIPane(session: session)
        for (row, segment) in [
            ("events", AgentsAPIPane.Segment.events), ("ask-before", .askBefore),
            ("integration", .integration), ("tokens", .tokens),
        ] {
            agents.land(on: row)
            #expect(agents.segment == segment, "\(row)")
        }

        let general = GeneralPane(session: session)
        general.land(on: "account")
        #expect(general.landings == 1)
    }

    /// A member has no Events, so a link to them stays where it is.
    @Test func aMemberStaysInWhatTheyMaySee() async {
        let agents = AgentsAPIPane(session: await session(.member))
        agents.land(on: "events")
        #expect(agents.segment == .tokens)
    }

    @Test func theWindowTakesTheRowToThePane() async throws {
        let settings = SettingsWindowController(session: await session())
        settings.fill()
        for id in ["general", "agents", "security"] {
            settings.select(pane: id, row: nil)
            let tabs = try #require(settings.window?.contentViewController as? NSTabViewController)
            let pane = tabs.tabViewItems[tabs.selectedTabViewItemIndex].viewController
            #expect((pane as? SettingsPaneController)?.landing != nil, "\(id)")
        }
    }

    /// As the window opens: nothing in the pane has the keyboard yet.
    @Test func findReachesTheFieldFromAnywhereInTheWindow() async throws {
        let settings = SettingsWindowController(session: await session())
        settings.fill()
        let window = try #require(settings.window)
        settings.select(pane: "overview", row: nil)
        window.contentViewController?.view.layoutSubtreeIfNeeded()
        let tabs = try #require(window.contentViewController as? NSTabViewController)
        let shown = tabs.tabViewItems[tabs.selectedTabViewItemIndex].viewController
        // AppKit says that a view appears only in a window on the screen.
        shown?.viewWillAppear()
        window.layoutIfNeeded()
        window.makeFirstResponder(nil)
        #expect(window.firstResponder === window)
        #expect(CommandCenter.shared.canPerform(.find, from: window))
        CommandCenter.shared.perform(.find, from: window)
        #expect((window.firstResponder as? NSText)?.delegate is NSSearchField)
        // Its other commands stay with what has the keyboard.
        window.makeFirstResponder(nil)
        settings.select(pane: "rules", row: nil)
        #expect(!CommandCenter.shared.canPerform(.find, from: window))
    }

    @Test func returnOpensWhatFitsBestAndFindGoesToTheField() async throws {
        let session = await session()
        let pane = SettingsOverviewPane(try #require(SettingsOverviewModel(session: session)))
        let open = SettingsRegistry.open
        defer { SettingsRegistry.open = open }
        var opened: [String?] = []
        SettingsRegistry.open = { opened += [$0, $1] }
        pane.openBest()
        #expect(opened.isEmpty, "nothing is typed")
        pane.text = "audit log"
        #expect(pane.isSearching && pane.places.map(\.name) == ["Audit log"])
        pane.openBest()
        #expect(opened == ["security", "audit"])
        #expect(pane.canPerform(.find) && !pane.canPerform(.newAccount))
    }
}
