import XCTest

/// Pictures of every segment and sheet. `scripts/capture` runs one; its variants that a window with
/// one size does not have are the same picture.
final class SettingsCaptureTests: SettingsUITestCase {
    /// One picture as the window is, or under `scripts/capture` one in light and one in dark. Light
    /// comes first for every picture, as in `capture`.
    private func capture(_ name: String) {
        guard suite.capturing else {
            picture(name, sizes: ["default"], appearance: "light")
            return checkAccessibility(name)
        }
        for (appearance, style) in [("light", XCUIDevice.Appearance.light), ("dark", .dark)] {
            setAppearance(style, of: settings)
            picture(name, sizes: ["default", "minimum"], appearance: appearance)
            auditCapture(name, appearance)
        }
        setAppearance(.light, of: settings)
    }

    func testOverview() {
        open("Overview")
        see(control("place.audit"), "sections")
        wait("they say how they stand") {
            (self.control("place.audit").value as? String ?? "").hasPrefix("Last change")
        }
        capture("settings-overview")
    }

    func testGeneral() {
        open("General")
        see(control("general.grafana"), "settings")
        capture("settings-general")
        settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -2000)
        capture("settings-general-end")
        settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: 2000)
        control("general.change-password").click()
        see(control("password.current"), "sheet")
        capture("settings-password")
    }

    func testTokens() {
        open("Agents & API", "Tokens")
        see(cell("ledger-helper", in: "tokens"), "token")
        cell("ledger-helper", in: "tokens").click()
        capture("settings-tokens")
        control("tokens.create").click()
        see(control("token.name"), "sheet")
        control("token.name").click()
        app.typeText("suite-agent")
        capture("settings-new-token")
        sheet.buttons["Create Token"].click()
        see(control("token.value"), "value")
        capture("settings-token")
        control("token.client").click()
        app.menuItems["Meta Muse"].click()
        see(control("token.step.1"), "the message")
        capture("settings-token-muse")
    }

    func testEvents() {
        open("Agents & API", "Events")
        see(cell("bill.late", in: "subscriptions"), "subscription")
        capture("settings-events")
        cell(Self.longOrigin, in: "receivers").click()
        reveal(control("events.allow"))
        control("events.allow").click()
        see(sheet.buttons["Cancel"], "question")
        capture("settings-allow")
        key(.return)
        gone(sheet, "the question")
        let hook = cell("https://receiver.example.com/hook", in: "webhooks")
        reveal(control("webhooks.add"))
        hook.click()
        capture("settings-webhooks")
        control("webhooks.deliveries").click()
        see(control("deliveries.done"), "deliveries")
        capture("settings-deliveries")
        key(.return)
        gone(sheet, "the deliveries")
        for (item, name) in [
            ("Add Webhook…", "settings-webhook"), ("Add for OpenClaw…", "settings-openclaw"),
        ] {
            control("webhooks.add").click()
            app.menuItems[item].click()
            see(control("webhook.url"), "sheet")
            capture(name)
            key(.escape)
            gone(sheet, "the sheet")
        }
    }

    func testAskBefore() {
        open("Agents & API", "Ask Me Before")
        see(control("agents.ask-before"), "choice")
        capture("settings-ask-before")
    }

    func testIntegration() {
        open("Agents & API", "Agent Purser UI Integration")
        see(control("integration.name"), "name")
        capture("settings-agent-ui")
    }

    func testDevices() {
        open("Devices")
        see(cell("Workshop Laptop", in: "devices"), "device")
        cell("Workshop Laptop", in: "devices").click()
        capture("settings-devices")
        control("devices.connect").click()
        see(control("connect-device.code"), "code")
        capture("settings-connect-device")
    }

    func testMember() {
        open("Agents & API", scene: "member")
        see(cell("kim-notes", in: "tokens"), "token")
        capture("settings-member")
    }
}
