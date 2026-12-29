import XCTest

/// The kit's fields, forms, alerts, Undo and filter, from the keyboard, in the gallery.
final class FormsTests: PurserUITestCase {
    private var gallery: XCUIApplication!

    /// The gallery is what these tests start and what `capture` takes a picture of.
    override var app: XCUIApplication! { gallery }

    private var window: XCUIElement { gallery.windows.firstMatch }
    private var fields: XCUIElement { window.staticTexts["fields"] }
    private var category: XCUIElement { window.staticTexts["category"] }
    private var answer: XCUIElement { window.staticTexts["answer"] }

    private func open(_ region: String = "en_US") {
        // Beside this test's own app: …/PurserUITests-Runner.app/Contents/PlugIns/PurserUITests.xctest
        var products = Bundle(for: Self.self).bundleURL
        for _ in 0..<4 { products.deleteLastPathComponent() }
        gallery = XCUIApplication(url: products.appending(path: "PurserGallery.app"))
        gallery.launchArguments = [
            "-ApplePersistenceIgnoreState", "YES", "-AppleLocale", region,
        ]
        gallery.launch()
        XCTAssertTrue(window.waitForExistence(timeout: 15))
        window.radioButtons["Forms"].firstMatch.click()
        XCTAssertTrue(fields.waitForExistence(timeout: 10))
    }

    private func key(_ key: String, _ modifiers: XCUIElement.KeyModifierFlags = []) {
        gallery.typeKey(key, modifierFlags: modifiers)
    }

    private func key(_ key: XCUIKeyboardKey, _ modifiers: XCUIElement.KeyModifierFlags = []) {
        gallery.typeKey(key, modifierFlags: modifiers)
    }

    private func expect(_ element: XCUIElement, _ text: String, line: UInt = #line) {
        let shown = NSPredicate(format: "value == %@ OR label == %@", text, text)
        let done = XCTNSPredicateExpectation(predicate: shown, object: element)
        XCTAssertEqual(
            XCTWaiter.wait(for: [done], timeout: 5), .completed,
            "shows \(element.value ?? "") \(element.label), not \(text)", line: line)
    }

    private func says(_ sentence: String, line: UInt = #line) {
        let found = gallery.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@ OR value == %@", sentence, sentence)
        ).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 5), "no “\(sentence)”", line: line)
    }

    /// Keeps a picture of the screen, for what `capture` cannot show: a sheet, a list, a popover.
    private func picture(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    private func showDetails() {
        // A link in a form and a button in an alert.
        let found = window.sheets.firstMatch.descendants(matching: .any)
            .matching(NSPredicate(format: "label == 'Show Details' OR title == 'Show Details'"))
        found.firstMatch.click()
    }

    /// Leaving while the samples load stops the load and not the gallery.
    func testLeavingTheTabAndComingBack() {
        open()
        for _ in 0..<3 {
            window.radioButtons["Table"].firstMatch.click()
            window.radioButtons["Forms"].firstMatch.click()
        }
        XCTAssertTrue(fields.waitForExistence(timeout: 10))
        XCTAssertEqual(gallery.state, .runningForeground)
    }

    func testDateKeys() {
        open()
        let date = window.datePickers["Date"].firstMatch
        XCTAssertTrue(date.waitForExistence(timeout: 5))
        date.click()
        key("t")
        expect(fields, "2026-12-26 · expenses.food.groceries · -83.12")
        key("-")
        expect(fields, "2026-12-25 · expenses.food.groceries · -83.12")
        key("+", .shift)
        key("+", .shift)
        key("+", .shift)
        expect(fields, "2026-12-28 · expenses.food.groceries · -83.12")
        says("Choose Dec 27, 2026 or an earlier date.")
        picture("pic-date")
    }

    func testCategoryCompletesAndOpensTheHierarchy() {
        open()
        let field = window.comboBoxes["Category"].firstMatch
        field.click()
        key("a", .command)
        gallery.typeText("auto")
        expect(fields, "2026-12-24 · expenses.auto · -83.12")
        key("a", .command)
        gallery.typeText("transfer to sav")
        key(.tab)
        expect(fields, "2026-12-24 · [assets.savings] · -83.12")
        XCTAssertEqual(field.value as? String, "Transfer to Savings")

        field.click()
        key("a", .command)
        gallery.typeText("rent")
        let before = fields.value as? String
        key(.downArrow)
        picture("pic-list")
        key(.downArrow)
        key(.return)
        XCTAssertNotEqual(fields.value as? String, before, "↓ did not reach the list")

        field.click()
        key("a", .command)
        gallery.typeText("no such thing")
        key(.tab)
        says("Choose a category from the list.")
        expect(fields, "2026-12-24 · none · -83.12")
    }

    func testAmountTakesTheRegionsSeparators() {
        open("de_DE")
        let field = window.textFields["Amount"].firstMatch
        field.click()
        key("a", .command)
        gallery.typeText("1.234,5\t")
        expect(fields, "2026-12-24 · expenses.food.groceries · 1234.5")
        XCTAssertEqual(field.value as? String, "1234,50")
        field.click()
        key("a", .command)
        gallery.typeText("12.50\t")
        says("Enter an amount, for example 1234,50.")
        expect(fields, "2026-12-24 · expenses.food.groceries · none")
    }

    func testAFailedSaveKeepsTheSheetOpen() {
        open()
        window.buttons["New Payment…"].click()
        let sheet = window.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        key(.return)
        says("Enter an amount.")

        let amount = sheet.textFields["Amount"].firstMatch
        amount.click()
        gallery.typeText("5")
        key(.return)
        says("A payment needs a payee.")
        showDetails()
        says("The server answered 422: a payment needs a payee")
        picture("pic-form")

        sheet.textFields["Payee"].firstMatch.click()
        gallery.typeText("Fourth Coffee")
        key(.return)
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "the saved form is still open")

        window.buttons["New Payment…"].click()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        key(.escape)
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "Escape did not cancel")
    }

    func testAlertsDefaultToWhatIsSafe() {
        open()
        let sheet = window.sheets.firstMatch
        for (button, press, result) in [
            ("Void…", XCUIKeyboardKey.return, "kept"), ("Mark Paid…", .return, "paid"),
            ("Void…", .escape, "kept"), ("Mark Paid…", .escape, "not paid"),
        ] {
            window.buttons[button].click()
            XCTAssertTrue(sheet.waitForExistence(timeout: 5))
            picture("pic-alert")
            key(press)
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "\(button) is still open")
            expect(answer, "Answer: \(result)")
        }
        window.buttons["Void…"].click()
        sheet.buttons["Void Transaction"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        expect(answer, "Answer: voided")

        // XCTest calls this one button not hittable, from the start, though a click reaches it. A
        // click at its place still fails if something is over it.
        window.buttons["Show Error"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .click()
        says("The occurrence is not open.")
        showDetails()
        says("The server answered 409 (not_open): the occurrence is not open")
        picture("pic-error")
    }

    func testUndoAndARefusedReverse() {
        open()
        window.buttons["Change Category"].click()
        expect(category, "Category: Dining")
        key("z", .command)
        expect(category, "Category: Groceries")
        key("z", [.command, .shift])
        expect(category, "Category: Dining")

        window.buttons["Change Category Once"].click()
        expect(category, "Category: Rent")
        key("z", .command)
        says("“Change Category” was not undone.")
        says("The transaction is matched.")
        key(.return)
        expect(category, "Category: Rent")
        // The refused step is gone and the one before it is next.
        key("z", .command)
        expect(category, "Category: Groceries")
    }

    func testFilterAppliesAtOnceAndTokensRemoveIt() {
        open()
        XCTAssertTrue(window.buttons["Remove filter: Without loan accounts"].exists)
        window.buttons["Filter"].firstMatch.click()
        let panel = gallery.popovers.firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        picture("pic-filter")
        panel.checkBoxes["Show voided"].click()
        XCTAssertTrue(
            window.buttons["Remove filter: Show voided"].waitForExistence(timeout: 5))
        key(.escape)
        window.buttons["Remove filter: Without loan accounts"].click()
        XCTAssertTrue(
            window.buttons["Remove filter: Without loan accounts"].waitForNonExistence(timeout: 5))
    }

    func testCapture() {
        open()
        capture("forms")
    }
}
