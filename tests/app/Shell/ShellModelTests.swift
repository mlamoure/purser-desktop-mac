import AppKit
import PurserKit
import Testing

@Suite struct PaneFitTests {
    @Test func theAgentGivesWayFirstThenTheSidebar() {
        let fit = PaneFit(sidebar: true, agent: true)
        #expect(fit.panes(in: 1200) == (true, true))
        #expect(fit.panes(in: 1080) == (true, true))
        #expect(fit.panes(in: 1079) == (true, false))
        #expect(fit.panes(in: 900) == (true, false))
        #expect(fit.panes(in: 799) == (false, false))
        // And they come back.
        #expect(fit.panes(in: 1300) == (true, true))
    }

    @Test func aPaneAskedForInAShortWindowTakesTheOthersPlace() {
        var fit = PaneFit()
        fit.toggleAgent(in: 900)
        #expect(fit.panes(in: 900) == (false, true))
        #expect(fit.panes(in: 1200) == (true, true))
        fit.toggleSidebar(in: 900)
        #expect(fit.panes(in: 900) == (true, false))
        #expect(fit.panes(in: 1200) == (true, false))
    }

    @Test func wideAgainForgetsWhichOneWaited() {
        var fit = PaneFit()
        fit.toggleAgent(in: 900)
        fit.resized(to: 1200)
        #expect(fit.panes(in: 900) == (true, false))
    }

    @Test func openedWithRoomForBothItGivesWayFirst() {
        var fit = PaneFit()
        fit.toggleAgent(in: 1300)
        #expect(fit.panes(in: 1300) == (true, true))
        #expect(fit.panes(in: 900) == (true, false))
    }

    @Test func aHiddenPaneStaysHidden() {
        var fit = PaneFit(sidebar: true, agent: true)
        fit.toggleSidebar(in: 1200)
        #expect(fit.panes(in: 1200) == (false, true))
        #expect(fit.panes(in: 900) == (false, true))
        fit.toggleAgent(in: 1200)
        #expect(fit.panes(in: 2000) == (false, false))
    }
}

@Suite struct WindowStateTests {
    @Test func itSurvivesTheDiskAndHoldsNoNames() throws {
        var state = WindowState(.account("a1", transaction: "t1"))
        state.back = [.init(route: .overview, page: Data([1])), .init(route: .bills)]
        state.forward = [.init(route: .holding(account: "a2", symbol: "VTI"))]
        state.folded = ["banking"]
        state.hidesSidebar = true
        state.sidebarWidth = 233
        state.showsAgent = true
        state.tabGroup = 1
        let data = try JSONEncoder().encode(state)
        #expect(try JSONDecoder().decode(WindowState.self, from: data) == state)
    }

    @Test func theClosedWindowsAreOfOneServerAndReadOnce() throws {
        let preferences = MemoryDefaults()
        let windows = [WindowState(.bills), WindowState(.spending)]
        let closed = ClosedWindows(server: "purser.example.com", windows: windows)
        closed.save(to: preferences)
        #expect(ClosedWindows.take(server: "purser.example.com", from: preferences) == windows)
        #expect(ClosedWindows.take(server: "purser.example.com", from: preferences).isEmpty)
        closed.save(to: preferences)
        #expect(ClosedWindows.take(server: "other.example.com", from: preferences).isEmpty)
        #expect(ClosedWindows.take(server: "purser.example.com", from: preferences).isEmpty)
    }
}

@MainActor @Suite struct SidebarModelTests {
    private let values = Values(locale: Locale(identifier: "en_US"), timeZone: .gmt)

    @Test func whatVoiceOverSays() {
        func say(_ row: SidebarRow) -> String { row.spoken(values) }
        let pages = SidebarModel.pages(attention: 16)
        #expect(pages.map(\.title) == Route.pages.map(\.title))
        #expect(say(pages[1]) == "Needs attention, 16 items")
        #expect(say(SidebarModel.pages(attention: 1)[1]) == "Needs attention, 1 item")
        #expect(say(SidebarModel.pages(attention: 0)[1]) == "Needs attention")
        let savings = SidebarRow(
            id: .account("s"), title: "Savings", isFavorite: true,
            trailing: .amount(Money("737.50"), currency: "USD"))
        #expect(
            say(savings) == "Favorite, Savings, "
                + values.spokenMoney(Money("737.50"), currency: "USD"))
        let unknown = SidebarRow(
            id: .account("x"), title: "Cash", trailing: .amount(nil, currency: "USD"))
        #expect(say(unknown) == "Cash, balance not known")
    }

    @Test func aGroupHasItsTotalAndItsPartsAreHeadings() throws {
        let accounts = [
            AccountSummary(
                id: "1", name: "Index", type: "brokerage", balance: Money("2"),
                investmentGroup: "brokerage"),
            AccountSummary(
                id: "2", name: "IRA", type: "brokerage", balance: Money("3"), currency: "EUR",
                investmentGroup: "retirement"),
        ]
        let row = SidebarModel.row(try #require(GroupedAccounts.list(accounts).first))
        #expect(row.trailing == .words("Mixed currencies"))
        #expect(row.children.map(\.title) == ["Brokerage", "Index", "Retirement", "IRA"])
        #expect(row.route == nil && row.children[0].route == nil)
        #expect(row.children[1].route == .account("1", transaction: nil))
    }

    @Test func everySymbolExists() {
        for route in Route.pages {
            let name = SidebarModel.symbol(route.kind)
            #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil)
        }
        for pane in SettingsRegistry.panes {
            #expect(NSImage(systemSymbolName: pane.symbol, accessibilityDescription: nil) != nil)
        }
    }
}

@MainActor @Suite struct SettingsPanesTests {
    @Test func aMemberDoesNotSeeTheAdministratorsPanes() {
        let all = SettingsRegistry.panes(forAdministrator: true).map(\.title)
        #expect(
            all == [
                "Overview", "General", "Connections", "Categories", "Rules", "Market Data",
                "Agents & API", "Devices", "Users", "Security",
            ])
        #expect(SettingsRegistry.panes(forAdministrator: false).map(\.title) == all.dropLast(2))
    }
}
