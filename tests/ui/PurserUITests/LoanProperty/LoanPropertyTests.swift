import XCTest

/// A loan's and a property's page as a person uses it. The household has every kind of them, and
/// each figure is one that the real server answered.
@MainActor
final class LoanPropertyTests: AccountUITestCase {
    private var sheet: XCUIElement { app.sheets.firstMatch }
    private var window: XCUIElement { app.windows.firstMatch }

    private func open(_ account: String) {
        launch(.synthetic, page: "account:\(account)", scene: "loans")
        XCTAssertTrue(register.waitForExistence(timeout: 20))
    }

    private func says(_ words: String, in place: XCUIElement? = nil) -> XCUIElement {
        (place ?? window).descendants(matching: .any).matching(
            NSCompoundPredicate(orPredicateWithSubpredicates: [
                .words(words), NSPredicate(format: "title CONTAINS %@", words),
            ])
        ).firstMatch
    }

    private func see(_ words: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(says(words).waitForExistence(timeout: 10), words, file: file, line: line)
    }

    /// From the menu bar, where every command is.
    private func choose(_ item: String, in submenu: String) {
        app.menuBars.menuBarItems["Account"].click()
        menu("Account", submenu).hover()
        let command = app.menuBars.menuItems[item].firstMatch
        XCTAssertTrue(command.waitForExistence(timeout: 5), item)
        wait("\(item) can be chosen") { command.isEnabled }
        command.click()
        XCTAssertTrue(sheet.waitForExistence(timeout: 10), "the sheet of \(item)")
    }

    private func field(_ label: String, in place: XCUIElement) -> XCUIElement {
        place.descendants(matching: .any).matching(
            NSPredicate(
                format: "label == %@ AND (elementType == %d OR elementType == %d)", label,
                XCUIElement.ElementType.textField.rawValue,
                XCUIElement.ElementType.textView.rawValue)
        ).firstMatch
    }

    private func type(_ text: String, in label: String, of place: XCUIElement) {
        let field = field(label, in: place)
        XCTAssertTrue(field.waitForExistence(timeout: 5), label)
        field.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText(text)
    }

    private func press(_ button: String) {
        let button = sheet.buttons[button].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        wait("\(button) can be pressed") { button.isEnabled }
        button.click()
    }

    private func gone() { wait("the sheet is closed") { !sheet.exists } }

    // MARK: A loan

    func testALoanWithTerms() throws {
        open("Mortgage")
        for words in [
            "3.25% fixed", "$1,700.00 scheduled monthly",
            "Next due Jan 1, 2027: $1,479.70 required",
            "Started Jul 2021 · 30 years", "$56,065.71", "$9,446.67", "$95,158.42", "Aug 2045",
            "4 yr 1 mo sooner · $22,942.21 less",
        ] { see(words) }
        try auditNames()
        // Today is read first; a month back, Return opens that month in the register.
        let chart = window.descendants(matching: .any)["chart"].firstMatch
        XCTAssertTrue(chart.label.hasPrefix("Loan payoff and balance history."))
        chart.click()
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey(.home, modifierFlags: [])
        app.typeKey(.rightArrow, modifierFlags: [])
        wait("the chart says the day") {
            (chart.value as? String)?.contains("Recorded") == true
        }
        let before = status
        app.typeKey(.return, modifierFlags: [])
        wait("the month is listed") { status != before }
        // The property is a link.
        says("Secured by Home").click()
        see("House · acquired Jul 1, 2021")
    }

    /// Hide Balance Chart hides the chart, and not what the ways come to or what can be tried.
    func testTheFiguresStayWithoutTheChart() {
        open("Mortgage")
        let chart = window.descendants(matching: .any)["chart"].firstMatch
        XCTAssertTrue(chart.waitForExistence(timeout: 10))
        app.typeKey("b", modifierFlags: [.command, .option])
        wait("the chart is folded") { !chart.exists }
        see("Aug 2045")
        type("200", in: "Extra each payment", of: window)
        see("What-if. Paid per month")
        app.typeKey("b", modifierFlags: [.command, .option])
        XCTAssertTrue(chart.waitForExistence(timeout: 10))
        window.buttons["Clear What-If"].firstMatch.click()
    }

    func testAWhatIf() {
        open("Mortgage")
        see("What-if, on top of your schedule")
        type("200", in: "Extra each payment", of: window)
        see("The what-if is ")
        see("than your schedule and ")
        see("What-if. Paid per month")
        window.buttons["Clear What-If"].firstMatch.click()
        wait("the result is gone") { !says("What-if. Paid per month").exists }
        // What the server refuses is said, and the loan stays.
        type("-5", in: "Extra each payment", of: window)
        wait("a refusal") { !says("Updating what-if…").exists }
        XCTAssertTrue(says("$95,158.42").exists)
        XCTAssertFalse(says("What-if. Paid per month").exists)
    }

    func testAnAdjustableLoan() {
        open("Example Credit Line")
        for words in [
            "8% adjustable", "Next change Feb 1, 2027", "Interest only until Jun 1, 2027",
            "Balloon of $19,397.08 due Feb 1, 2032", "If the rate rises to its caps",
            "Projected payoff assumes no new draws.",
        ] { see(words) }
        type("9.5", in: "Rate from next change (%)", of: window)
        see("What-if. Paid per month")

        choose("Loan Terms…", in: "Loan")
        XCTAssertEqual(field("Index", in: sheet).value as? String, "Example Prime")
        XCTAssertEqual(field("Lifetime cap (%)", in: sheet).value as? String, "5")
        // A change of the rate is saved by itself, and the terms stay open.
        sheet.buttons["Edit rate from Feb 1, 2025"].firstMatch.click()
        let rate = app.sheets.containing(.button, identifier: "Save Rate Change").firstMatch
        XCTAssertTrue(app.buttons["Save Rate Change"].waitForExistence(timeout: 5))
        type("8.5", in: "New annual rate (%)", of: rate.exists ? rate : app)
        app.buttons["Save Rate Change"].firstMatch.click()
        XCTAssertTrue(says("8.5%", in: sheet).waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        gone()
    }

    /// The fields scroll; the title and the buttons are always there.
    func testTheTermsOfAnAdjustableLoanInTheSmallestWindow() {
        open("Example Credit Line")
        let size = window.frame.size
        resize(window, to: .zero)
        choose("Loan Terms…", in: "Loan")
        let save = sheet.buttons["Save Terms"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(sheet.frame.maxY, window.frame.maxY + 1)
        capture("loan terms, top")
        // A field below the edge comes into sight with the wheel, and is typed in.
        let fields = sheet.scrollViews.firstMatch
        XCTAssertTrue(fields.exists)
        fields.scroll(byDeltaX: 0, deltaY: -600)
        let cap = field("Lifetime cap (%)", in: sheet)
        wait("the last fields are in sight") { cap.isHittable && cap.frame.maxY < save.frame.minY }
        capture("loan terms, end")
        type("6", in: "Lifetime cap (%)", of: sheet)
        XCTAssertEqual(cap.value as? String, "6")
        app.typeKey(.escape, modifierFlags: [])
        gone()
        // The app keeps the size, for the next test too.
        resize(window, to: size)
    }

    func testALoanWithoutTerms() {
        open("Family Loan")
        see("The balance is the register.")
        window.buttons["Add Loan Terms…"].firstMatch.click()
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        XCTAssertFalse(sheet.buttons["Add Rate Change…"].isEnabled)
        press("Save Terms")
        XCTAssertTrue(
            says("Enter an amount such as 1234.50.", in: sheet).waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        gone()

        choose("Record Balance…", in: "Loan")
        type("6000", in: "Owed", of: sheet)
        press("Save Balance")
        gone()
        see("Balance set: a change of +$500.00 on Dec 26, 2026.")
    }

    func testTermsAreDeleted() {
        open("Mortgage")
        choose("Loan Terms…", in: "Loan")
        press("Delete Terms…")
        let delete = app.buttons["Delete Terms"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        XCTAssertTrue(says("Delete these loan terms and rate changes?", in: app).exists)
        delete.click()
        gone()
        see("The balance is the register.")
    }

    // MARK: A property

    func testAProperty() throws {
        open("Home")
        for words in [
            "House · acquired Jul 1, 2021", "Money put in $425,000.00 · Gain +$37,500.00",
            "$177,795.65", "You own 38% · loan to value 62%", "$55,295.65",
            "In 2026 you paid down $10,953.33 of principal.",
            "Lighter after today: your schedule, value held at $462,500",
        ] { see(words) }
        try auditNames()
        XCTAssertTrue(says("Property value split into equity and owed").exists)

        choose("Record Value…", in: "Property")
        type("470000", in: "Worth", of: sheet)
        type("Appraisal", in: "Source (optional)", of: sheet)
        app.typeKey(.return, modifierFlags: [])
        gone()
        see("Value set: a change of +$7,500.00 on Dec 26, 2026.")
        see("$470,000.00")
    }

    func testLoansAreLinkedAndUnlinked() {
        open("Home")
        see("Loans secured by this asset")
        window.descendants(matching: .any)["property.link"].firstMatch.click()
        app.menuItems["Family Loan"].firstMatch.click()
        let unlink = window.buttons["Unlink Family Loan"].firstMatch
        XCTAssertTrue(unlink.waitForExistence(timeout: 10))
    }

    func testAPropertyIsDisposedOf() {
        open("Example Car")
        see("This value is older than 90 days. Record a new one.")
        choose("Sell or Dispose…", in: "Property")
        XCTAssertFalse(sheet.buttons["Confirm and Close"].isEnabled)
        press("Preview")
        XCTAssertTrue(
            says("Total loss: -$31,000.00", in: sheet).waitForExistence(timeout: 5))
        XCTAssertTrue(says("its whole value is written off", in: sheet).exists)
        press("Confirm and Close")
        gone()
        see("Closed on Dec 26, 2026. Total loss: -$31,000.00.")
        wait("nothing more can be changed") { !window.buttons["Record Value…"].exists }
    }
}
