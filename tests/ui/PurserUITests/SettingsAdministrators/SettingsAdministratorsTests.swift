import XCTest

/// Settings › Users and › Security with its audit log, on synthetic data.
final class SettingsAdministratorsTests: SettingsAdministratorsCase {
    // MARK: Users

    func testAddingAUserAndDismissingTheCode() throws {
        open("Users")
        XCTAssertTrue(user("sam@example.com").waitForExistence(timeout: 10))
        try auditNames()
        window.buttons["users.add"].click()
        let add = sheet.buttons["Add User"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        XCTAssertFalse(add.isEnabled, "there is no address yet")
        let email = sheet.textFields["user.email"]
        email.click()

        // One the server has, whose refusal is by the field, and then a new one.
        email.typeText("sam@example.com\r")
        XCTAssertTrue(text("Email already exists").waitForExistence(timeout: 5))
        email.click()
        app.typeKey("a", modifierFlags: .command)
        email.typeText("alex@example.com")
        sheet.popUpButtons["user.role"].click()
        app.menuItems["admin"].click()
        add.click()

        let done = sheet.buttons["code.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        let code = try code()
        sheet.buttons["code.copy"].click()
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), code)
        // It is not shown again, so Escape does not lose it.
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(done.exists)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(user("alex@example.com").waitForExistence(timeout: 5))
        XCTAssertTrue(user("alex@example.com").label.contains(", admin, code not used yet, "))
        XCTAssertFalse(text(code).exists)
        leaveSettings()
    }

    /// From the keyboard alone: type to select, and the row's own button.
    func testResettingAPassword() throws {
        open("Users")
        XCTAssertTrue(user("sam@example.com").waitForExistence(timeout: 10))
        app.typeText("sam")
        let reset = window.buttons["users.password"]
        wait("a reset") { reset.isEnabled && self.name(reset) == "Reset Password…" }
        reset.click()
        let ask = sheet.buttons["Reset Password"]
        XCTAssertTrue(ask.waitForExistence(timeout: 5))
        // It cannot be undone, so Return does not do it.
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(user("sam@example.com").label.contains(", password, "))

        reset.click()
        XCTAssertTrue(ask.waitForExistence(timeout: 5))
        ask.click()
        let done = sheet.buttons["code.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        XCTAssertTrue(text("Their old password no longer works").exists)
        XCTAssertFalse(try code().isEmpty)
        done.click()
        wait("waits for the code") {
            self.user("sam@example.com").label.contains("code not used yet, works until ")
        }

        // One's own password is changed where one's account is.
        user("suite.admin@example.com").click()
        wait("one's own") { self.name(reset) == "Change Password…" }
        // Only a linked person can be unlinked.
        XCTAssertFalse(window.buttons["users.unlink"].isEnabled)
        user("jordan@example.com").click()
        wait("linked") { self.window.buttons["users.unlink"].isEnabled }
        window.buttons["users.unlink"].click()
        XCTAssertTrue(text("Linked through https://").waitForExistence(timeout: 5))
        sheet.buttons["Unlink SSO"].click()
        wait("unlinked") { self.user("jordan@example.com").label.contains("no sign-in yet") }
        leaveSettings()
    }

    func testAMemberSeesNeitherPane() {
        launch(.synthetic, scene: "member")
        openSettings()
        app.toolbars.buttons["Devices"].click()
        XCTAssertTrue(app.windows["Devices"].waitForExistence(timeout: 5))
        for pane in ["Users", "Security"] { XCTAssertFalse(app.toolbars.buttons[pane].exists) }
        leaveSettings()
    }

    // MARK: Security

    func testABadSessionLimitIsRefused() throws {
        open("Security")
        let days = window.textFields["security.session_ttl_days"]
        XCTAssertTrue(days.waitForExistence(timeout: 10))
        try auditNames()
        XCTAssertEqual(days.value as? String, "7")
        replace(days, with: "400")
        app.typeKey(.tab, modifierFlags: [])
        let problem = text("Session lifetime must be between 1 and 365 days")
        XCTAssertTrue(problem.waitForExistence(timeout: 5))
        XCTAssertEqual(days.value as? String, "400", "what was typed stays")
        // Escape brings back the one that applies.
        days.click()
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(problem.waitForNonExistence(timeout: 5))
        XCTAssertEqual(days.value as? String, "7")

        // A good one applies when the field is left.
        replace(days, with: "14")
        app.typeKey(.tab, modifierFlags: [])
        show("Users")
        show("Security")
        XCTAssertTrue(days.waitForExistence(timeout: 5))
        wait("kept") { days.value as? String == "14" }

        // Also when the pointer goes to the other segment, which does not take the keyboard.
        replace(days, with: "21")
        openAuditLog()
        window.radioButtons["Security"].click()
        XCTAssertTrue(days.waitForExistence(timeout: 5))
        wait("kept too") { days.value as? String == "21" }
        leaveSettings()
    }

    func testAShorterLimitAsksFirst() {
        open("Security")
        let hours = window.textFields["security.session_idle_hours"]
        XCTAssertTrue(hours.waitForExistence(timeout: 10))
        replace(hours, with: "1")
        app.typeKey(.tab, modifierFlags: [])
        let shorten = sheet.buttons["Shorten"]
        XCTAssertTrue(shorten.waitForExistence(timeout: 5))
        XCTAssertTrue(text("Shorten the idle timeout to 1 hour?").exists)
        XCTAssertTrue(text("is signed out at once, for everyone").exists)
        // Return says no, and the limit that applies is back.
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(shorten.waitForNonExistence(timeout: 5))
        wait("as it was") { hours.value as? String == "8" }
        replace(hours, with: "1")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(shorten.waitForExistence(timeout: 5))
        shorten.click()
        XCTAssertTrue(shorten.waitForNonExistence(timeout: 5))
        wait("shorter") { hours.value as? String == "1" }

        // Going to another pane asks there.
        let days = window.textFields["security.grant_ttl_days"]
        replace(days, with: "30")
        show("Users")
        XCTAssertTrue(shorten.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(shorten.waitForNonExistence(timeout: 5))
        show("Security")
        XCTAssertTrue(days.waitForExistence(timeout: 5))
        wait("not shorter") { days.value as? String == "90" }

        // Closing the window leaves nobody to ask, so nothing changes.
        replace(days, with: "30")
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(window.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.sheets.firstMatch.waitForExistence(timeout: 1))
        openSettings()
        show("Security")
        XCTAssertTrue(days.waitForExistence(timeout: 5))
        wait("still not shorter") { days.value as? String == "90" }
        leaveSettings()
    }

    func testRecordingTheKey() throws {
        open("Security")
        let record = window.buttons["security.key.record"]
        XCTAssertTrue(record.waitForExistence(timeout: 10))
        // What is encrypted is a list, an item for each phrase.
        window.disclosureTriangles.firstMatch.click()
        let scopes = window.descendants(matching: .any).matching(identifier: "security.scope")
        XCTAssertTrue(scopes.firstMatch.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(scopes.count, 10)

        record.click()
        let confirm = sheet.buttons["key.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertFalse(confirm.isEnabled)
        sheet.buttons["key.copy"].click()
        XCTAssertEqual(NSPasteboard.general.string(forType: .string)?.count, 44)
        sheet.checkBoxes["key.stored"].click()
        // Return alone does not end the only showing.
        app.typeKey(.return, modifierFlags: [])
        XCTAssertFalse(sheet.waitForNonExistence(timeout: 1))
        confirm.click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(record.waitForNonExistence(timeout: 5), "the server never shows it again")
        XCTAssertFalse(text("not yet").exists)
        leaveSettings()
    }

    func testSingleSignOnIsSavedTogether() {
        open("Security")
        let change = window.buttons["security.signon.change"]
        XCTAssertTrue(change.waitForExistence(timeout: 10))
        change.click()
        let save = sheet.buttons["Save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertFalse(save.isEnabled)
        for (field, words) in [
            (sheet.textFields["signon.issuer"], "https://auth.example.com/"),
            (sheet.textFields["signon.client"], "purser"),
            (sheet.secureTextFields["signon.secret"], "synthetic-client-secret"),
        ] {
            field.click()
            field.typeText(words)
        }
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(text("Enabled · https://auth.example.com/").waitForExistence(timeout: 5))
        // The secret is not read back.
        change.click()
        let secret = sheet.secureTextFields["signon.secret"]
        XCTAssertTrue(secret.waitForExistence(timeout: 5))
        XCTAssertEqual(secret.value as? String ?? "", "")
        XCTAssertEqual(secret.label, "Client secret, set")

        // Another provider does not get the secret of this one.
        let issuer = sheet.textFields["signon.issuer"]
        replace(issuer, with: "https://other.example.com/")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(text("Enter the new provider's client secret.").waitForExistence(timeout: 5))
        // Return does not turn it off either: it saves, and then says no.
        issuer.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeKey(.delete, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        let off = app.sheets.buttons["Turn Off"].firstMatch
        XCTAssertTrue(off.waitForExistence(timeout: 5))
        XCTAssertTrue(text("People who sign in only through single sign-on").exists)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(off.waitForNonExistence(timeout: 5))
        XCTAssertTrue(secret.exists, "the sheet is still open")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(text("Enabled · https://auth.example.com/").exists)
        leaveSettings()
    }

    // MARK: Audit log

    func testFilteringAndExportingTheAuditLog() throws {
        open("Security")
        XCTAssertFalse(isEnabled("File", "Export…"))
        openAuditLog()
        try auditNames()
        let first = spoken(0)
        XCTAssertTrue(first.contains(", Household planner, integration, "), first)

        // The keyboard is in the table: the arrows choose, and what is under it follows.
        app.typeKey(.downArrow, modifierFlags: [])
        XCTAssertTrue(window.buttons["audit.related"].waitForExistence(timeout: 5))
        XCTAssertTrue(text("Household planner · acting for Suite Admin").exists)
        XCTAssertTrue(isEnabled("Edit", "Copy"))
        XCTAssertFalse(isEnabled("Edit", "Find…"))

        // Filter: denied ones only, which is a token that a click takes away.
        let all = entries.count
        window.buttons["audit.filter"].click()
        let outcome = app.popovers.popUpButtons["audit.outcome"]
        XCTAssertTrue(outcome.waitForExistence(timeout: 5))
        outcome.click()
        app.menuItems["Denied"].click()
        app.typeKey(.escape, modifierFlags: [])
        wait("only the denied") { self.entries.count < all && self.entries.count > 0 }
        XCTAssertTrue(spoken(0).contains(", Denied"))

        app.typeKey("e", modifierFlags: [.command, .shift])
        let save = sheet.buttons["Save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        // The system's panel writes into the test machine's own Documents.
        let name = "purser-audit-\(UUID().uuidString.prefix(8))"
        app.typeKey("a", modifierFlags: .command)
        app.typeText(name)
        save.click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))

        window.buttons["Remove filter: Denied"].click()
        wait("all again") { self.entries.count == all }

        // Related activity, and back to what was there.
        app.typeKey(.downArrow, modifierFlags: [])
        window.buttons["audit.related"].click()
        let related = window.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Remove filter: Related request: '"))
        XCTAssertTrue(related.firstMatch.waitForExistence(timeout: 5))
        related.firstMatch.click()
        wait("the view before") {
            self.window.popUpButtons["audit.view"].value as? String == "Data shared"
        }
        leaveSettings()
    }

    /// The save panel is the system's own. The server ends the sign-in while it is open.
    func testSigningOutDuringAnExport() throws {
        launch(.signedIn)
        openSettings()
        show("Security")
        window.radioButtons["Audit Log"].click()
        // Not before the log is read.
        wait("can export") { self.isEnabled("File", "Export…") }
        app.typeKey("e", modifierFlags: [.command, .shift])
        XCTAssertTrue(sheet.buttons["Save"].waitForExistence(timeout: 10))
        try revokeDevice()
        XCTAssertTrue(window.waitForNonExistence(timeout: 20))
        XCTAssertEqual(app.sheets.count, 0)
        XCTAssertEqual(app.state, .runningForeground, "it is still there")
        XCTAssertTrue(app.buttons["connect.signIn"].waitForExistence(timeout: 20))
    }

    /// Views, a filter that finds nothing, and Reset, without the pointer in the table.
    func testTheAuditLogsViews() {
        open("Security")
        openAuditLog()
        for view in ["Changes made", "Access & permissions", "Technical activity"] {
            window.popUpButtons["audit.view"].click()
            app.menuItems[view].click()
            wait(view) { self.entries.count > 0 }
        }
        window.buttons["audit.filter"].click()
        let external = app.popovers.checkBoxes["Only calls that included external identifiers"]
        XCTAssertTrue(external.waitForExistence(timeout: 5))
        external.click()
        XCTAssertTrue(
            text("No recorded activity matches these filters.").waitForExistence(timeout: 5))
        XCTAssertTrue(text("These filters require recorded response evidence.").exists)
        app.popovers.buttons["audit.reset"].click()
        app.typeKey(.escape, modifierFlags: [])
        wait("everything again") { self.entries.count > 0 }
        leaveSettings()
    }

    // MARK: The keyboard alone

    /// Once a pane is up the pointer is not used: Tab goes to every control, Space presses it.
    func testUsersFromTheKeyboardAlone() {
        open("Users")
        XCTAssertTrue(user("sam@example.com").waitForExistence(timeout: 10))
        app.typeText("sam")
        tab(to: window.buttons["users.password"])
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(sheet.buttons["Reset Password"].waitForExistence(timeout: 5))
        tab(to: sheet.buttons["Reset Password"])
        app.typeKey(.space, modifierFlags: [])
        copyTheCodeAndClose()
        tab(to: window.buttons["users.add"])
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        // The address has the keyboard at once.
        app.typeText("alex@example.com\r")
        copyTheCodeAndClose()
        XCTAssertTrue(user("alex@example.com").waitForExistence(timeout: 5))
        leaveSettings()
    }

    private func copyTheCodeAndClose() {
        let done = sheet.buttons["code.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        // A Return too many does not close the only showing.
        app.typeKey(.return, modifierFlags: [])
        XCTAssertFalse(done.waitForNonExistence(timeout: 1))
        tab(to: sheet.buttons["code.copy"])
        app.typeKey(.space, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
    }

    func testSecurityFromTheKeyboardAlone() {
        open("Security")
        XCTAssertTrue(window.buttons["security.key.record"].waitForExistence(timeout: 10))
        tab(to: window.buttons["security.key.record"])
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        tab(to: sheet.checkBoxes["key.stored"])
        app.typeKey(.space, modifierFlags: [])
        wait("can confirm") { self.sheet.buttons["key.confirm"].isEnabled }
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        tab(to: window.buttons["security.signon.change"])
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        // The first field has the keyboard at once.
        wait("the issuer") {
            self.sheet.textFields["signon.issuer"].value(forKey: "hasKeyboardFocus") as? Bool
                == true
        }
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        let hours = window.textFields["security.session_idle_hours"]
        tab(to: hours)
        app.typeKey("a", modifierFlags: .command)
        app.typeText("12\t")
        wait("applied") { hours.value as? String == "12" }

        // The second segment, whose table then has the keyboard.
        tab(to: window.radioButtons["Security"])
        app.typeKey(.rightArrow, modifierFlags: [])
        app.typeKey(.space, modifierFlags: [])
        wait("the log") { self.entries.count > 0 }
        app.typeKey(.downArrow, modifierFlags: [])
        XCTAssertTrue(window.buttons["audit.related"].waitForExistence(timeout: 5))
        tab(to: window.buttons["audit.related"])
        tab(to: window.buttons["audit.filter"])
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(app.popovers.firstMatch.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.popovers.firstMatch.waitForNonExistence(timeout: 5))
        app.typeKey("e", modifierFlags: [.command, .shift])
        XCTAssertTrue(sheet.buttons["Save"].waitForExistence(timeout: 10))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        leaveSettings()
    }
}
