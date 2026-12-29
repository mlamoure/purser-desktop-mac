import AppKit
import SwiftUI
import Testing

@testable import PurserKit

/// Every control is named, and by one name.
@MainActor @Suite(.serialized) struct SettingsVoiceTests {
    init() {
        Spoken.start()
    }

    private func session() async -> AppSession {
        let session = AppSession(
            options: LaunchOptions(environment: [
                "PURSER_SYNTHETIC": "1", "PURSER_SYNTHETIC_ROWS": "20",
            ]), openURL: { _ in })
        // Plaid shows only where the server has it on.
        if let backend = session.synthetic, let config = backend.handler(of: "/config") {
            backend.answer("/config") { request in
                let answer = try config(request).decode(JSONValue.self)
                return try .synthetic(answer.with(["plaid_enabled": true]))
            }
            backend.answer("/plaid") { _ in
                try .synthetic(["client_id_set": true, "secret_set": true, "configured": true])
            }
        }
        session.start()
        #expect(await happens { session.person != nil && session.sync?.hasReadConnections == true })
        return session
    }

    /// Waits for the controls, which come with the pane's reads.
    private func controls(_ what: String, _ window: NSWindow, _ names: [String]) async {
        let roles: Set = [
            "AXTextField", "AXPopUpButton", "AXRadioGroup", "AXCheckBox", "AXDateTimeArea",
            "AXComboBox", "AXTextArea",
        ]
        var said: [Spoken] = []
        let areThere = await happens {
            window.contentView?.layoutSubtreeIfNeeded()
            said = Spoken.all(in: window.contentView).filter { roles.contains($0.role) }
            return names.allSatisfy { name in said.contains { $0.label.contains(name) } }
        }
        #expect(areThere, "\(what): \(said.map(\.label))")
        #expect(said.filter(\.isSaidTwice).map(\.label) == [], "\(what)")
    }

    private func window(_ controller: NSViewController) -> NSWindow {
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        return window
    }

    private func open<Pane: PaneHandling>(
        _ id: String, _: Pane.Type, _ session: AppSession
    ) throws -> (Pane, NSWindow) {
        let registered = try #require(
            SettingsRegistry.panes(forAdministrator: true).first { $0.id == id })
        let controller = try #require(registered.make?(session) as? SettingsPaneController)
        let window = window(controller)
        let keeper = try #require(controller.commands as? PaneKeeper<Pane>)
        keeper.follow(true)
        return (try #require(keeper.pane), window)
    }

    /// Opens a sheet, looks at its controls and closes it.
    private func sheet(
        _ what: String, on window: NSWindow, _ names: [String], open: () -> Void
    ) async throws {
        open()
        #expect(await happens { window.attachedSheet != nil }, "\(what)")
        let sheet = try #require(window.attachedSheet)
        await controls(what, sheet, names)
        window.endSheet(sheet)
        sheet.orderOut(nil)
    }

    @Test func generalNamesEachControlOnce() async throws {
        let pane = GeneralPane(session: await session())
        let controller = SettingsPaneController(
            place: pane.place, follow: pane.follow, content: GeneralPaneView(pane: pane))
        let window = window(controller)
        pane.follow(true)
        await controls("general", window, ["Transfer window", "Grafana URL"])
        try await sheet("password", on: window, ["Current password"]) { pane.changePassword() }
    }

    @Test func agentsNamesEachControlOnce() async throws {
        let pane = AgentsAPIPane(session: await session())
        let controller = SettingsPaneController(
            place: pane.place, follow: pane.follow, content: AgentsAPIPaneView(pane: pane))
        let window = window(controller)
        pane.follow(true)
        for (segment, names) in [
            (AgentsAPIPane.Segment.tokens, ["Agents & API"]), (.events, []),
            (.askBefore, ["Ask me before these changes"]), (.integration, ["Agent icon"]),
        ] {
            pane.segment = segment
            await controls(segment.rawValue, window, names)
        }
        try await sheet("token", on: window, ["Token name", "Expires"]) { pane.tokens.create() }
        try await sheet("webhook", on: window, ["Address", "Direction"]) {
            pane.events.add(.generic)
        }
    }

    @Test func theDataPanesNameEachControlOnce() async throws {
        let session = await session()
        let (connections, first) = try open("connections", ConnectionsPane.self, session)
        await controls("connections", first, ["Sync schedule"])
        try await sheet("add", on: first, ["Setup token"]) { connections.add() }
        #expect(await happens { connections.model.plaid != nil })
        try await sheet("plaid", on: first, ["Client ID"]) { connections.showPlaid() }
        let (market, second) = try open("market-data", MarketPane.self, session)
        await controls("market data", second, ["Stale after"])
        try await sheet("stocks", on: second, ["Provider"]) { market.showStocks() }
        let (categories, third) = try open("categories", CategoriesPane.self, session)
        #expect(await happens { categories.model.ai != nil })
        try await sheet("AI", on: third, ["Provider"]) { categories.showProvider() }
        categories.part = .ai
        await controls("AI settings", third, ["Daily limit", "Minimum confidence"])
    }

    @Test func aFormsRowNamesItsFieldOnce() async {
        struct Rows: View {
            @State var text = "a"
            @State var day = LedgerDay("2026-12-01")!
            @State var amount = Money("1.00")
            var body: some View {
                Form {
                    FormRow("Payee", field: "payee") { TextField("Payee", text: $text) }
                    FormRow("Day", field: "day") { DateFieldView(value: $day, today: day) }
                    FormRow("Amount", field: "amount") {
                        AmountFieldView(value: $amount, currency: "USD")
                    }
                    LabeledContent("Limit") {
                        AppliedField(label: "Limit", value: "5", unit: "days") { _ in nil }
                    }
                    LabeledContent("Zone") {
                        SettingField(label: "Zone", id: "zone", value: "UTC") { _ in }
                    }
                    LabeledContent("Ask") {
                        SettingPicker(
                            label: "Ask", id: "ask", value: 1, choices: [(1, "Always")]
                        ) { _ in }
                    }
                }
                .formStyle(.columns)
            }
        }
        await controls(
            "a form", window(NSHostingController(rootView: Rows())),
            ["Payee", "Limit, days", "Zone", "Ask"])
        // The same controls outside a form have their names too.
        let alone = VStack {
            AppliedField(label: "Limit", value: "5") { _ in nil }
            SettingField(label: "Zone", id: "zone", value: "UTC") { _ in }
            SettingPicker(label: "Ask", id: "ask", value: 1, choices: [(1, "Always")]) { _ in }
        }
        await controls(
            "alone", window(NSHostingController(rootView: alone)), ["Limit", "Zone", "Ask"])
    }
}
