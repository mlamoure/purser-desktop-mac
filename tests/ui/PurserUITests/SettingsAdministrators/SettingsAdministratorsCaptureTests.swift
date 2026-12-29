import AppKit
import XCTest

/// Pictures of Settings › Users and › Security, for `scripts/capture`.
final class SettingsAdministratorsCaptureTests: SettingsAdministratorsCase {
    func testCaptureUsers() {
        open("Users")
        XCTAssertTrue(user("jordan@example.com").waitForExistence(timeout: 10))
        user("jordan@example.com").click()
        picture("users")
    }

    func testCaptureAddUser() {
        open("Users")
        window.buttons["users.add"].click()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        sheet.textFields["user.email"].click()
        app.typeText("alex@example.com")
        picture("users-add")
        app.typeKey(.escape, modifierFlags: [])
    }

    func testCaptureCode() {
        open("Users")
        XCTAssertTrue(user("sam@example.com").waitForExistence(timeout: 10))
        user("sam@example.com").click()
        window.buttons["users.password"].click()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        sheet.buttons["Reset Password"].click()
        XCTAssertTrue(sheet.buttons["code.done"].waitForExistence(timeout: 5))
        picture("users-code")
        sheet.buttons["code.done"].click()
    }

    func testCaptureSecurity() {
        open("Security")
        XCTAssertTrue(window.buttons["security.key.record"].waitForExistence(timeout: 10))
        picture("security")
    }

    func testCaptureKey() {
        open("Security")
        XCTAssertTrue(window.buttons["security.key.record"].waitForExistence(timeout: 10))
        window.buttons["security.key.record"].click()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        picture("security-key")
        app.typeKey(.escape, modifierFlags: [])
    }

    func testCaptureSignOn() {
        open("Security")
        XCTAssertTrue(window.buttons["security.signon.change"].waitForExistence(timeout: 10))
        window.buttons["security.signon.change"].click()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        picture("security-signon")
        app.typeKey(.escape, modifierFlags: [])
    }

    func testCaptureLimit() {
        open("Security")
        let hours = window.textFields["security.session_idle_hours"]
        XCTAssertTrue(hours.waitForExistence(timeout: 10))
        replace(hours, with: "1")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(sheet.buttons["Shorten"].waitForExistence(timeout: 5))
        picture("security-limit")
        app.typeKey(.escape, modifierFlags: [])
    }

    func testCaptureAuditAccess() {
        open("Security")
        openAuditLog()
        window.popUpButtons["audit.view"].click()
        app.menuItems["Access & permissions"].click()
        wait("the sign-ins") { self.spoken(0).contains(" session, ") }
        entries.element(boundBy: 0).click()
        picture("audit-access")
    }

    func testCaptureAudit() {
        open("Security")
        openAuditLog()
        // One with something to tell.
        entries.element(boundBy: 4).click()
        picture("audit")
    }

    func testCaptureAuditFilter() {
        open("Security")
        openAuditLog()
        window.buttons["audit.filter"].click()
        XCTAssertTrue(app.popovers.firstMatch.waitForExistence(timeout: 5))
        picture("audit-filter")
        app.typeKey(.escape, modifierFlags: [])
    }

    /// The Settings window has one size, so its picture at the default size is also the one at the
    /// minimum. `capture` drags the window smaller, which this one does not allow.
    private func picture(_ screen: String) {
        guard suite.capturing else { return checkAccessibility(screen) }
        for (name, style) in [("light", XCUIDevice.Appearance.light), ("dark", .dark)] {
            XCUIDevice.shared.appearance = style
            // The system cross-fades between the two.
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 1.5))
            guard let data = pixels() else { return XCTFail("no picture of \(screen)") }
            for size in ["default", "minimum"] {
                let picture = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
                picture.name = "\(screen)--\(size)--\(name)"
                picture.lifetime = .keepAlways
                add(picture)
            }
            auditCapture(screen, name)
        }
        XCUIDevice.shared.appearance = .light
    }

    /// The window with its sheet or popover, which can reach past its edge.
    private func pixels() -> Data? {
        let picture = XCUIScreen.main.screenshot().image
        guard let image = picture.cgImage(forProposedRect: nil, context: nil, hints: nil),
            let screen = NSScreen.screens.first
        else { return nil }
        let scale = CGFloat(image.width) / screen.frame.width
        let over = [sheet, app.popovers.firstMatch].filter(\.exists).map(\.frame)
        let area = over.reduce(window.frame) { $0.union($1) }
            .applying(CGAffineTransform(scaleX: scale, y: scale))
        return image.cropping(to: area).flatMap {
            NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:])
        }
    }
}
