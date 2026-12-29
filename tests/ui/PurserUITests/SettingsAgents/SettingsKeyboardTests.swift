import XCTest

/// The three panes with the keyboard alone, and what VoiceOver says there. No test here touches
/// the pointer once its pane is open.
final class SettingsKeyboardTests: SettingsUITestCase {
    /// Opens a pane, with Tab stopping at every control: a setting of the system that ⌃F7 turns.
    private func openForKeys(_ pane: String, _ segment: String? = nil, first id: String) {
        open(pane, segment)
        see(control(id), id)
        for _ in 0..<2 {
            for _ in 0..<14 where !hasKeyboard(control(id)) { key(.tab) }
            if hasKeyboard(control(id)) { return }
            key(.F7, .control)
        }
        XCTFail("Tab does not reach \(id)")
    }

    func testGeneral() {
        openForKeys("General", first: "general.change-password")
        for id in [
            "general.time-zone", "general.matching", "general.transfer-window",
            "general.entry-days", "general.attention-days", "general.schedule-days",
            "general.grafana",
        ] {
            tab(to: id)
        }
        app.typeText("https://grafana.example.com/")
        key(.tab)
        XCTAssertFalse(control("general.grafana.problem").exists)
        tab(to: "general.change-password")
        key(.space)
        see(control("password.current"), "sheet")
        for id in ["password.current", "password.new", "password.again"] { tab(to: id) }
        key(.escape)
        gone(sheet, "the sheet")
    }

    func testTokens() {
        openForKeys("Agents & API", "Tokens", first: "tokens.create")
        key(.space)
        see(control("token.name"), "sheet")
        tab(to: "token.name")
        app.typeText("keyboard-agent")
        key(.return)
        see(control("token.value"), "value")
        // A Return too many does not close the only showing.
        key(.return)
        key(.return)
        XCTAssertFalse(control("token.value").waitForNonExistence(timeout: 1))
        tab(to: "token.copy")
        key(.space)
        key(.return)
        gone(control("token.value"), "the value")
        see(cell("keyboard-agent", in: "tokens"), "token")

        tab(to: "tokens")
        app.typeText("keyb")
        XCTAssertTrue(control("tokens.revoke").isEnabled)
        key(.delete, .command)
        let revoke = sheet.buttons["Revoke"]
        see(revoke, "question")
        // Return keeps the token: ending it is a choice.
        key(.return)
        gone(revoke, "the question")
        XCTAssertTrue(cell("keyboard-agent", in: "tokens").exists)
        key(.delete, .command)
        see(revoke, "question")
        for _ in 0..<4 where !hasKeyboard(revoke) { key(.tab) }
        key(.space)
        gone(cell("keyboard-agent", in: "tokens"), "the token")
    }

    func testDevices() {
        openForKeys("Devices", first: "devices")
        app.typeText("Workshop")
        tab(to: "devices.rename")
        key(.space)
        see(control("devices.name"), "field")
        app.typeKey("a", modifierFlags: .command)
        app.typeText("Garden Laptop")
        key(.return)
        see(cell("Garden Laptop", in: "devices"), "new name")
        tab(to: "devices.connect")
        key(.space)
        see(control("connect-device.code"), "code")
        key(.return)
        gone(sheet, "the sheet")
    }

    func testEvents() {
        openForKeys("Agents & API", "Events", first: "receivers")
        key(.downArrow)
        tab(to: "events.allow")
        key(.space)
        let allow = sheet.buttons["Allow"]
        see(allow, "question")
        for _ in 0..<4 where !hasKeyboard(allow) { key(.tab) }
        XCTAssertTrue(hasKeyboard(allow))
        key(.space)
        gone(cell("https://agent-gateway.example.com", in: "receivers"), "the request")
        tab(to: "events.origins")
        tab(to: "subscriptions")
        key(.downArrow)
        tab(to: "events.end")
        tab(to: "webhooks")
        key(.downArrow)
        tab(to: "webhooks.edit")
        key(.space)
        see(control("webhook.url"), "sheet")
        key(.escape)
        gone(sheet, "the sheet")
        tab(to: "webhooks.deliveries")
    }

    /// Accessibility Inspector finds nothing without a name in any of them or in their sheets.
    func testNamesForVoiceOver() throws {
        open("General")
        see(control("general.grafana"), "settings")
        try auditNames()
        control("general.change-password").click()
        see(control("password.current"), "sheet")
        try auditNames()
        key(.escape)
        gone(sheet, "the sheet")
        settings.toolbars.buttons["Devices"].click()
        see(cell("Workshop Laptop", in: "devices"), "device")
        try auditNames()
        control("devices.connect").click()
        see(control("connect-device.code"), "code")
        try auditNames()
        key(.escape)
        gone(sheet, "the sheet")
        settings.toolbars.buttons["Agents & API"].click()
        for (segment, id) in [
            ("Tokens", "tokens"), ("Events", "webhooks"), ("Ask Me Before", "agents.ask-before"),
            ("Agent Purser UI Integration", "integration.name"),
        ] {
            choose(segment)
            see(control(id), id)
            try auditNames()
        }
        choose("Events")
        reveal(control("webhooks.add"))
        control("webhooks.add").click()
        app.menuItems["Add Webhook…"].click()
        see(control("webhook.url"), "sheet")
        try auditNames()
        key(.escape)
        gone(sheet, "the sheet")
        choose("Tokens")
        control("tokens.create").click()
        see(control("token.name"), "sheet")
        try auditNames()
        control("token.name").click()
        app.typeText("suite-agent\r")
        see(control("token.value"), "value")
        try auditNames()
    }
}
