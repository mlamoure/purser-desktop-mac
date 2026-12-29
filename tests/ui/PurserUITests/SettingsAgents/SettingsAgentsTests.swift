import AppKit
import XCTest

/// Settings › General, Agents & API and Devices: every flow of the web's pages.
final class SettingsAgentsTests: SettingsUITestCase {
    // MARK: Overview

    private func place(_ id: String) -> XCUIElement { control("place.\(id)") }

    func testTheOverviewSaysHowEachSectionStandsAndOpensIt() {
        open("Overview")
        see(place("rules"), "rules")
        wait("their states are read") {
            ["connections", "categories", "rules", "marketData", "agents", "users", "audit"]
                .allSatisfy { !(self.place($0).value as? String ?? "").isEmpty }
        }
        XCTAssertTrue(
            (place("rules").value as? String ?? "").contains("to review"), "its drafts are there")
        reveal(place("audit"))
        place("audit").click()
        XCTAssertTrue(app.windows["Security"].waitForExistence(timeout: 5))
        see(settings.radioButtons["Audit Log"], "audit log")
        XCTAssertEqual(settings.radioButtons["Audit Log"].value as? Int, 1)
    }

    func testASettingIsFoundByTheWebsName() {
        open("Overview")
        see(place("devices"), "devices")
        app.typeKey("f", modifierFlags: .command)
        app.typeText("signed-in dev")
        gone(place("rules"), "what does not fit")
        XCTAssertTrue(place("devices").exists)
        key(.return)
        XCTAssertTrue(app.windows["Devices"].waitForExistence(timeout: 5))
    }

    func testAMembersOverviewHasNoAdministration() {
        open("Overview", scene: "member")
        see(place("account"), "account")
        for id in ["general", "users", "security", "audit"] { XCTAssertFalse(place(id).exists) }
        place("account").click()
        XCTAssertTrue(app.windows["General"].waitForExistence(timeout: 5))
    }

    // MARK: Tokens

    func testCreateCopyAndRevokeAToken() throws {
        open("Agents & API", "Tokens")
        see(cell("ledger-helper", in: "tokens"), "token")
        control("tokens.create").click()
        see(control("token.name"), "sheet")
        XCTAssertFalse(sheet.buttons["Create Token"].isEnabled)
        see(text("Enter a token name."), "hint")
        control("token.name").click()
        app.typeText("suite-agent")
        sheet.buttons["Create Token"].click()

        // The value shows once: copied only by the person, and gone after Done.
        let shown = control("token.value")
        see(shown, "value")
        let value = value(shown)
        XCTAssertTrue(value.hasPrefix("purser_"), value)
        XCTAssertEqual(shown.elementType, .staticText, "VoiceOver reads it as text")
        XCTAssertNotEqual(NSPasteboard.general.string(forType: .string), value)
        see(control("token.pasted"), "what pasting it does")
        control("token.copy").click()
        wait("it is copied") { NSPasteboard.general.string(forType: .string) == value }
        let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        XCTAssertTrue(NSPasteboard.general.types?.contains(concealed) == true)
        XCTAssertTrue(self.value(control("token.step.0")).contains(value), "Claude Code's step")
        control("token.client").click()
        app.menuItems["Codex"].click()
        wait("Codex's steps") {
            self.value(self.control("token.step.0")).contains("[mcp_servers.purser]")
        }
        copyTheMessageToMuse(without: value)
        control("token.done").click()
        gone(shown, "the value")
        XCTAssertFalse(text(value).exists)

        see(cell("suite-agent", in: "tokens"), "new token")
        cell("suite-agent", in: "tokens").click()
        control("tokens.revoke").click()
        see(sheet.staticTexts["Revoke the token “suite-agent”?"], "question")
        sheet.buttons["Cancel"].click()
        gone(sheet, "the question")
        XCTAssertTrue(cell("suite-agent", in: "tokens").exists)
        // Edit › Delete is the same command.
        cell("suite-agent", in: "tokens").click()
        key(.delete, .command)
        confirm("Revoke")
        gone(cell("suite-agent", in: "tokens"), "the revoked token")

        XCTAssertFalse(cell("old-import", in: "tokens").exists)
        control("tokens.expired").click()
        see(cell("old-import", in: "tokens"), "expired token")
        XCTAssertTrue(cell("suite-agent", in: "tokens").exists)
    }

    /// It goes into a chat, so nothing of the token may be in it, in any form Copy writes.
    private func copyTheMessageToMuse(without token: String) {
        control("token.client").click()
        app.menuItems["Meta Muse"].click()
        let message = control("token.step.1")
        see(message, "the message")
        XCTAssertTrue(control("token.docs").exists)
        XCTAssertTrue(value(message).contains("https://purser.example.com/mcp"), value(message))
        see(text("Paste it there, never into the chat."), "where the token goes")
        control("token.step.1.copy").click()
        wait("the message is copied") {
            NSPasteboard.general.string(forType: .string)?.hasPrefix("Connect to my Purser") == true
        }
        for item in NSPasteboard.general.pasteboardItems ?? [] {
            for type in item.types {
                let data = item.data(forType: type) ?? Data()
                for encoding in [String.Encoding.utf8, .utf16LittleEndian] {
                    XCTAssertNil(data.range(of: token.data(using: encoding)!), type.rawValue)
                }
            }
        }
        let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        XCTAssertFalse(NSPasteboard.general.types?.contains(concealed) == true, "no secret")
    }

    /// A name another program chose is shown as it is, and nothing in it can be clicked.
    func testANameIsNeverALink() {
        let name = "[x](https://b.example.com)"
        open("Agents & API", "Tokens")
        control("tokens.create").click()
        see(control("token.name"), "sheet")
        control("token.name").click()
        app.typeText(name)
        sheet.buttons["Create Token"].click()
        see(control("token.done"), "token")
        control("token.done").click()
        see(cell(name, in: "tokens"), "its name")
        control("tokens.create").click()
        see(control("token.identity"), "sheet")
        control("token.identity").click()
        see(
            app.menuItems.matching(NSPredicate(format: "title CONTAINS %@", name)).firstMatch,
            "its name in the menu")
        key(.escape)
        XCTAssertEqual(settings.links.matching(NSPredicate(format: "label == 'x'")).count, 0)
        key(.escape)
        gone(sheet, "the sheet")
        cell(name, in: "tokens").click()
        control("tokens.revoke").click()
        see(sheet.staticTexts["Revoke the token “\(name)”?"], "question")
    }

    // MARK: Devices

    func testRenameAndSignOutADevice() {
        open("Devices")
        let device = cell("Workshop Laptop", in: "devices")
        see(device, "device")
        see(text("this Mac"), "this Mac")
        device.click()
        control("devices.rename").click()
        see(control("devices.name"), "field")
        app.typeKey("a", modifierFlags: .command)
        app.typeText("Attic Laptop\r")
        see(cell("Attic Laptop", in: "devices"), "new name")

        cell("Kitchen Desktop", in: "devices").click()
        control("devices.sign-out").click()
        see(text("Kitchen Desktop (kim@example.com)?"), "question")
        confirm("Revoke")
        gone(cell("Kitchen Desktop", in: "devices"), "the device")

    }

    /// This Mac signs out like everywhere else, on the server too: the windows close and Connect
    /// opens.
    func testSignOutThisMac() {
        open("Devices", nil, .signedIn)
        let mine = table("devices").staticTexts.matching(
            NSPredicate(format: "value CONTAINS %@", "this Mac")
        ).firstMatch
        see(mine, "this Mac")
        mine.click()
        control("devices.sign-out").click()
        confirm("Sign Out")
        gone(settings, "Settings")
    }

    /// What was typed in a sheet goes with the sign-in, whatever is open on top of it.
    func testSignOutWithASheetOpen() {
        open("General", nil, .signedIn)
        control("general.change-password").click()
        see(control("password.current"), "sheet")
        control("password.current").click()
        app.typeText("example-only")
        app.menuBars.menuBarItems["Purser"].click()
        app.menuBars.menuItems["Sign Out"].click()
        let confirm = app.sheets.buttons["Sign Out"].firstMatch
        see(confirm, "question")
        confirm.click()
        gone(settings, "Settings")
        XCTAssertEqual(app.sheets.count, 0)
        XCTAssertFalse(app.secureTextFields.firstMatch.exists)
    }

    func testConnectADevice() {
        open("Devices")
        control("devices.connect").click()
        let code = control("connect-device.code")
        see(code, "code")
        XCTAssertEqual(code.label, "QR code of the connection link")
        XCTAssertTrue(value(control("connect-device.link")).hasPrefix("purser://connect?url="))
        control("connect-device.copy").click()
        wait("the link is copied") {
            NSPasteboard.general.string(forType: .string)?.hasPrefix("purser://connect") == true
        }
        key(.escape)
        gone(code, "the sheet")
    }

    // MARK: Events

    func testAllowAReceiverAndEndASubscription() {
        open("Agents & API", "Events")
        let origin = cell("https://agent-gateway.example.com", in: "receivers")
        see(origin, "request")
        reveal(origin)
        // An address whose end, where its real domain is, does not fit its cell.
        let long = SettingsUITestCase.longOrigin
        cell(long, in: "receivers").click()
        reveal(control("events.request.origin"))
        XCTAssertEqual(value(control("events.request.origin")), long)
        XCTAssertGreaterThan(control("events.request.origin").frame.height, 20, "on two lines")
        reveal(control("events.allow"))
        control("events.allow").click()
        see(sheet.staticTexts.matching(Self.contains(long)).firstMatch, "the whole address")
        XCTAssertTrue(
            sheet.staticTexts.matching(Self.contains("ledger-helper")).firstMatch.exists)
        // Return keeps it from being allowed.
        key(.return)
        gone(sheet, "the question")
        XCTAssertTrue(cell(long, in: "receivers").exists)
        XCTAssertFalse(value(control("events.origins")).contains(long))

        origin.click()
        reveal(control("events.allow"))
        control("events.allow").click()
        confirm("Allow")
        gone(origin, "the allowed request")
        wait("it is an allowed origin") {
            self.value(self.control("events.origins")).contains("https://agent-gateway.example.com")
        }
        let subscription = cell("bill.late", in: "subscriptions")
        reveal(subscription)
        subscription.click()
        reveal(control("events.end"))
        control("events.end").click()
        confirm("End")
        gone(subscription, "the subscription")
    }

    func testAddTestAndTurnOffAWebhook() {
        open("Agents & API", "Events")
        reveal(control("webhooks.add"))
        control("webhooks.add").click()
        app.menuItems["Add Webhook…"].click()
        see(control("webhook.url"), "sheet")
        control("webhook.url").click()
        app.typeText("http://suite.example.com/hook")
        control("webhook.header-value").click()
        app.typeText("Bearer example-only")
        sheet.buttons["Add"].click()
        // The server's own sentence, and never what was typed as a secret.
        see(text("is sent only over https"), "refusal")
        XCTAssertFalse(text("example-only").exists)
        replace(control("webhook.url"), with: "https://suite.example.com/hook")
        sheet.buttons["Add"].click()
        gone(sheet, "the sheet")

        let added = cell("https://suite.example.com/hook", in: "webhooks")
        see(added, "webhook")
        reveal(control("webhooks.add"))
        added.click()
        control("webhooks.test").click()
        see(text("Test not delivered: "), "result")
        control("webhooks.deliveries").click()
        see(control("deliveries.done"), "deliveries")
        key(.return)
        gone(sheet, "the deliveries")

        added.click()
        control("webhooks.edit").click()
        see(control("webhook.header-value"), "sheet")
        XCTAssertEqual(value(control("webhook.header-value")), "", "a stored secret never shows")
        see(text("Stored encrypted and never shown."), "help")
        // Another host does not get the stored header by itself.
        replace(control("webhook.url"), with: "https://elsewhere.example.com/hook")
        see(control("webhook.moved"), "warning")
        XCTAssertFalse(sheet.buttons["Save"].isEnabled)
        key(.escape)
        gone(sheet, "the sheet")

        added.click()
        key(.delete, .command)
        confirm("Turn Off")
        see(control("webhooks.turn-on"), "Turn On")
        XCTAssertFalse(control("webhooks.turn-off").isEnabled)
        control("webhooks.turn-on").click()
        gone(control("webhooks.turn-on"), "Turn On")
    }

    func testAskBeforeAndTheAgentsName() {
        open("Agents & API", "Ask Me Before")
        let ask = control("agents.ask-before")
        see(ask, "choice")
        ask.click()
        app.menuItems.element(boundBy: app.menuItems.count - 1).click()
        wait("it is chosen") { !self.value(ask).hasPrefix("Off") }
        choose("Agent Purser UI Integration")
        let name = control("integration.name")
        see(name, "name")
        replace(name, with: "Books Helper\r")
        wait("the preview follows") {
            self.control("integration.preview").value as? String == "Books Helper"
        }
    }

    // MARK: General

    func testChangeTheTimeZone() {
        open("General")
        let zone = control("general.time-zone")
        see(zone, "time zone")
        replace(zone, with: "Mars/Olympus\r")
        see(control("general.time-zone.problem"), "refusal")
        XCTAssertEqual(value(zone), "Mars/Olympus", "what was typed stays")
        replace(zone, with: "Europe/Paris\r")
        gone(control("general.time-zone.problem"), "the refusal")
        // A number that cannot be is not sent, and stays with the reason.
        let days = control("general.attention-days")
        reveal(days)
        replace(days, with: "none\r")
        see(control("general.attention-days.problem"), "reason")
        key(.escape)
        wait("it is as before") { self.value(days) == "90" }
        // What was changed is there again when the pane is.
        settings.toolbars.buttons["Devices"].click()
        see(table("devices"), "Devices")
        settings.toolbars.buttons["General"].click()
        wait("the zone stayed") { self.value(self.control("general.time-zone")) == "Europe/Paris" }
    }

    func testChangeThePassword() {
        open("General")
        see(control("general.change-password"), "button")
        control("general.change-password").click()
        let current = control("password.current")
        see(current, "sheet")
        let action = sheet.buttons["Change Password"]
        XCTAssertFalse(action.isEnabled)
        current.click()
        app.typeText("not-the-password\t")
        app.typeText("suite-only-password-0002\t")
        app.typeText("suite-only-password-0002")
        XCTAssertTrue(action.isEnabled)
        key(.return)
        see(text("Check your current password."), "refusal")
        replace(current, with: "suite-only-password-0001")
        key(.return)
        // The synthetic household has no sign-in to end; `testSignOutThisMac` ends a real one.
        gone(sheet, "the sheet")
    }

    /// Somebody who is signed in and forgot the password has a code from an administrator.
    func testAOneTimeCodeInPlaceOfThePassword() {
        open("General")
        see(control("general.change-password"), "button")
        control("general.change-password").click()
        see(control("password.useCode"), "one-time code")
        control("password.useCode").click()
        let code = control("reset.code")
        see(code, "the sheet for the code")
        gone(control("password.current"), "the first sheet")
        XCTAssertFalse(value(control("reset.email")).isEmpty, "whose code it is")
        // The email is there, so the keyboard is in the field after it.
        wait("the keyboard in the code") {
            code.value(forKey: "hasKeyboardFocus") as? Bool == true
        }
        XCTAssertFalse(sheet.buttons["Set Password"].isEnabled)
        key(.escape)
        gone(code, "the sheet")
        XCTAssertTrue(control("general.change-password").exists)
    }

    // MARK: A member

    func testAMembersView() {
        open("General", scene: "member")
        see(text("kim@example.com"), "email")
        see(control("general.change-password"), "Change Password")
        XCTAssertFalse(control("general.time-zone").exists)
        XCTAssertFalse(control("general.grafana").exists)

        settings.toolbars.buttons["Agents & API"].click()
        see(cell("kim-notes", in: "tokens"), "their token")
        XCTAssertFalse(control("tokens.create").exists)
        XCTAssertEqual(
            settings.radioButtons.allElementsBoundByIndex.map(\.label),
            ["Tokens", "Agent Purser UI Integration"])
        choose("Agent Purser UI Integration")
        see(control("integration.name"), "name")
        XCTAssertFalse(control("integration.name").isEnabled)
        XCTAssertFalse(control("integration.enabled").isEnabled)

        settings.toolbars.buttons["Devices"].click()
        see(cell("Kitchen Desktop", in: "devices"), "their device")
        XCTAssertFalse(cell("Workshop Laptop", in: "devices").exists)
        XCTAssertFalse(table("devices").buttons["User"].exists)
    }
}
