import XCTest

/// Transactions: each filter and its token, a suggestion, a selection link, the scope of a search
/// and the categories of several rows.
final class TransactionsTests: TransactionsUITestCase {
    func testEachViewAndFilterIsATokenOrASegment() {
        open()
        let all = status
        app.typeKey("]", modifierFlags: [.command, .shift])
        app.typeKey("]", modifierFlags: [.command, .shift])
        wait("Upcoming") { status != all }
        app.typeKey("]", modifierFlags: [.command, .shift])
        wait("All Activity again") { status == all }

        choose("View", "Show Voided")
        XCTAssertTrue(token("Voided").waitForExistence(timeout: 10))
        token("Voided").click()
        wait("no voided rows") { status == all }

        // The rest are in the popover, each with a token that takes it off again.
        for (field, typed, words) in [
            ("Account", "Everyday Checking", "Account: Everyday Checking"),
            ("Category", "Fuel", "Category: Fuel"), ("Payee", "Contoso Coffee", "Payee: Contoso"),
        ] {
            filterButton.click()
            let combo = popover.comboBoxes[field].firstMatch
            XCTAssertTrue(combo.waitForExistence(timeout: 10), field)
            combo.click()
            app.typeText(typed)
            app.typeKey(.return, modifierFlags: [])
            app.typeKey(.escape, modifierFlags: [])
            closePopover()
            XCTAssertTrue(token(words).waitForExistence(timeout: 10), words)
            wait("fewer rows") { status != all }
            token(words).click()
            wait("every row without \(field)") { status == all }
        }
    }

    func testNeedsReviewAndStatusAreTokens() {
        open()
        let all = status
        filterButton.click()
        let review = popover.checkBoxes.matching(
            NSPredicate(
                format: "label BEGINSWITH 'Needs Review' OR title BEGINSWITH 'Needs Review'")
        ).firstMatch
        XCTAssertTrue(review.waitForExistence(timeout: 10))
        review.click()
        closePopover()
        XCTAssertTrue(token("Needs Review").waitForExistence(timeout: 10))
        filterButton.click()
        let status = popover.popUpButtons["Status"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        status.click()
        app.menuItems["Posted"].firstMatch.click()
        closePopover()
        XCTAssertTrue(token("Posted").waitForExistence(timeout: 10))
        app.links["Clear All"].firstMatch.click()
        wait("every row") { self.status == all }
        XCTAssertFalse(token("Posted").exists)
    }

    func testTheAccountsOfALinkAreTokens() {
        open()
        let all = status
        filterButton.click()
        let first = popover.checkBoxes.matching(
            NSPredicate(format: "label == 'Everyday Checking' OR title == 'Everyday Checking'")
        ).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        // Clear of the popover's foot, which lies over the list.
        popover.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -300)
        first.click()
        closePopover()
        XCTAssertTrue(token("Without Everyday Checking").waitForExistence(timeout: 10))
        wait("fewer rows") { status != all }
        app.links["Clear All"].firstMatch.click()
        wait("every row") { status == all }
    }

    func testSearchSuggestsAndTheScopeWidens() {
        launch(
            .synthetic, page: "account:Everyday Checking",
            environment: ["PURSER_SYNTHETIC_ROWS": "300"])
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 20))
        search("cofee")
        let scope = app.radioButtons["Every Account"]
        XCTAssertTrue(scope.waitForExistence(timeout: 10))
        scope.click()
        wait("Transactions is in front") { isInFront("Transactions") }
        XCTAssertEqual(app.searchFields.firstMatch.value as? String, "cofee")
        let suggestion = app.buttons["Search for “coffee”"]
        XCTAssertTrue(suggestion.waitForExistence(timeout: 10))
        suggestion.click()
        XCTAssertTrue(cell("Contoso Coffee").waitForExistence(timeout: 10))
        app.typeKey("g", modifierFlags: .command)
        wait("the first is selected") { status.contains("1 selected") }
        app.radioButtons["This Account"].click()
        wait("the account again") { isInFront("Everyday Checking") }
        XCTAssertEqual(app.searchFields.firstMatch.value as? String, "coffee")
    }

    /// The synthetic answers are fifty thousand rows. Letters keep up with the keys.
    func testTypingIsNotHeldUpByFiftyThousandRows() {
        open(rows: 50_000)
        search("coffee")
        XCTAssertEqual(app.searchFields.firstMatch.value as? String, "coffee")
        XCTAssertTrue(cell("Contoso Coffee").waitForExistence(timeout: 60))
        app.typeKey("a", modifierFlags: .command)
        app.typeText("fuel")
        XCTAssertTrue(cell("Fabrikam Fuel").waitForExistence(timeout: 60))
        XCTAssertFalse(cell("Contoso Coffee").exists)
    }

    func testBackReturnsToTheSearchTheScrollAndTheSelection() {
        open()
        search("coffee")
        XCTAssertTrue(cell("Contoso Coffee").waitForExistence(timeout: 15))
        app.typeKey("g", modifierFlags: .command)
        // Its sum is read after it.
        wait("a row is selected") {
            status.contains("1 selected") && !status.contains("Adding up")
        }
        let chosen = status
        app.typeKey("5", modifierFlags: .command)
        wait("another page") { !isInFront("Transactions") }
        app.typeKey("[", modifierFlags: .command)
        wait("back to “\(chosen)”") { isInFront("Transactions") && status == chosen }
        XCTAssertEqual(app.searchFields.firstMatch.value as? String, "coffee")
    }

    func testOpenInRegisterIsInTheMenuBar() {
        open()
        let row = table.staticTexts.matching(
            NSPredicate(format: "value == 'Fabrikam Fuel'")
        ).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.click()
        choose("Transaction", "Open in Register")
        wait("its account") { !isInFront("Transactions") }
        wait("the row is selected there") { status.contains("1 selected") }
    }

    func testEveryRowHasItsWords() throws {
        // Few rows, because the audit asks about every one there is, and a token above them.
        open(page: "transactions?category=expenses.food.coffee")
        XCTAssertTrue(line(", in Everyday Checking").waitForExistence(timeout: 10))
        // A tip under the pointer is the system's own, and has no name.
        app.staticTexts["table.status"].hover()
        // The test before this one can leave the pointer on a token, whose tip then fades.
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 2))
        try auditNames()
    }

    /// The answers are recorded: rows of other states than posted are refused in the sheet.
    func testSeveralRowsTakeOneCategory() {
        open()
        let all = status
        search("coffee")
        wait("fewer rows") { status != all }
        cell("Contoso Coffee").click()
        app.typeKey(.downArrow, modifierFlags: .shift)
        app.typeKey(.downArrow, modifierFlags: .shift)
        wait("three rows") { status.contains("3 selected") }
        app.typeKey("l", modifierFlags: .command)
        let sheet = app.windows.firstMatch.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        sheet.comboBoxes.firstMatch.click()
        app.typeText("Pharmacy")
        app.typeKey(.tab, modifierFlags: [])
        let change = sheet.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Change ' AND enabled == true")
        ).firstMatch
        XCTAssertTrue(change.waitForExistence(timeout: 10))
        change.click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
        XCTAssertTrue(cell("Pharmacy").waitForExistence(timeout: 10))
    }

    /// The whole row from the keyboard. The recorded account's register keeps it; the synthetic list
    /// of every account does not, which the page then says.
    func testAddingWithAnAccount() {
        open()
        app.typeKey("n", modifierFlags: .command)
        XCTAssertTrue(field("Account").waitForExistence(timeout: 10))
        XCTAssertTrue(
            text(containing: "Choose the account the transaction belongs to.").exists)
        // Without an account Return saves nothing.
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(field("Payee").exists)
        app.typeText("Joint Checking\t")
        wait("what becomes of the row") {
            text(containing: "When the bank’s transaction matches").exists
        }
        // Past the month, the day and the year of the date, which is today.
        app.typeText("\t\t\tFourth Coffee\t")
        app.typeText("Coffee (Food & drink)\t")
        app.typeText("4.75\r")
        wait("the fields are gone") { !field("Payee").exists }
        let open = app.buttons["Open in Register"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.click()
        wait("the account") { isInFront("Joint Checking") }
        XCTAssertTrue(
            app.windows.firstMatch.staticTexts.matching(
                NSPredicate(format: "value == 'Fourth Coffee'")
            ).firstMatch.waitForExistence(timeout: 10))
    }

    /// A row of the list is changed where it stands, as in its register.
    func testARowIsEditedInTheList() {
        open()
        let all = status
        filterButton.click()
        let combo = popover.comboBoxes["Account"].firstMatch
        XCTAssertTrue(combo.waitForExistence(timeout: 10))
        combo.click()
        app.typeText("Joint Checking")
        app.typeKey(.return, modifierFlags: [])
        app.typeKey(.escape, modifierFlags: [])
        closePopover()
        wait("the account's rows") { status != all }
        cell("Wingtip Hardware").click()
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(field("Amount").waitForExistence(timeout: 10))
        XCTAssertFalse(field("Account").exists, "a row stays on its account")
        field("Amount").click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText("-39.40")
        field("Memo").click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText("Paint\r")
        wait("saved") { !field("Memo").exists }
        XCTAssertTrue(cell("-$39.40").waitForExistence(timeout: 10))
    }

    // MARK: On the server

    /// The server takes the row for the account that was chosen, and the list selects it. That
    /// account has no bank feed, so the row counts at once and is voided, not deleted, afterwards.
    /// The suite's own server has one account: `scripts/ui --profile review TransactionsTests`.
    func testANewRowIsSelectedAndVoided() throws {
        open(.signedIn)
        let all = status
        // Told by its 50,000 rows: to look for an account among them takes minutes.
        guard Int(all.filter(\.isNumber)) ?? 0 < 10_000 else {
            throw XCTSkip("this server has no Savings; run it with --profile review")
        }
        app.typeKey("n", modifierFlags: .command)
        XCTAssertTrue(field("Account").waitForExistence(timeout: 10))
        app.typeText("Savings\t\t\t\tFourth Coffee\t")
        app.typeText("Coffee (Food & drink)\t")
        app.typeText("4.75\r")
        wait("it is there and selected") {
            status.contains("1 selected") && status.contains("$4.75") && !status.hasPrefix(all)
        }
        XCTAssertTrue(line("Fourth Coffee").label.contains("in Savings"))
        choose("Transaction", "Void…")
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        sheet.textFields.firstMatch.click()
        app.typeText("Listed twice\r")
        wait("it no longer counts") { status.hasPrefix(all) }
    }

    /// Pending rows, which are changed in place. The suite's own server has none:
    /// `scripts/ui --profile review TransactionsTests`.
    func testSeveralCategoriesAtOnce() throws {
        open(.signedIn)
        let all = status
        search("status:pending")
        wait("the search") { status != all }
        // Two that were entered by hand.
        let row = cell("Example Bistro")
        guard row.waitForExistence(timeout: 10) else {
            throw XCTSkip("this server has no pending row; run it with --profile review")
        }
        // What an earlier run gave them stays.
        let category = cell("Pharmacy").exists ? "Groceries" : "Pharmacy"
        row.click()
        XCUIElement.perform(withKeyModifiers: .command) { cell("Corner Hardware").click() }
        wait("two rows") { status.contains("2 selected") }
        app.typeKey("l", modifierFlags: .command)
        let sheet = app.windows.firstMatch.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        sheet.comboBoxes.firstMatch.click()
        app.typeText(category)
        app.typeKey(.tab, modifierFlags: [])
        let change = sheet.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Change ' AND enabled == true")
        ).firstMatch
        XCTAssertTrue(change.waitForExistence(timeout: 10))
        change.click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
        XCTAssertTrue(cell(category).waitForExistence(timeout: 10))
        undoIsDimmed()
    }

    func testASelectionLinkShowsItsRows() throws {
        launch(.synthetic, page: "selection:e736dbd8-8621-4f69-955d-d420ca80300a")
        wait("one row") { status.hasPrefix("1 transaction") }
        XCTAssertTrue(isInFront("Selected transactions"))
        XCTAssertTrue(cell("Example Bank Notice").exists)
    }

    // MARK: Helpers

    private var filterButton: XCUIElement { app.windows.firstMatch.buttons["Filter"].firstMatch }
    private var popover: XCUIElement { app.popovers.firstMatch }

    /// One of the fields of the row that is open.
    private func field(_ label: String) -> XCUIElement {
        table.descendants(matching: .any).matching(
            NSPredicate(
                format: "label == %@ AND elementType IN %@", label,
                [
                    XCUIElement.ElementType.textField.rawValue,
                    XCUIElement.ElementType.comboBox.rawValue,
                ])
        ).firstMatch
    }

    private func closePopover() {
        if popover.exists { app.typeKey(.escape, modifierFlags: []) }
        XCTAssertTrue(popover.waitForNonExistence(timeout: 5))
    }
}

final class TransactionsCaptureTests: TransactionsUITestCase {
    func testCapture() {
        open(.signedIn)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 2))
        capture("transactions")
    }

    func testCaptureNew() {
        open(.signedIn)
        app.typeKey("n", modifierFlags: .command)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 2))
        capture("transactions-new")
    }

    /// A search and a filter, with rows under the toolbar, the tokens and the table's header.
    func testCaptureSearch() {
        open(.signedIn)
        choose("View", "Show Voided")
        XCTAssertTrue(token("Voided").waitForExistence(timeout: 10))
        let all = status
        search("coffee")
        wait("fewer rows") { status != all && !status.isEmpty && !status.hasPrefix("0") }
        table.scroll(byDeltaX: 0, deltaY: -130)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 2))
        capture("transactions-search")
    }

    func testCaptureGoTo() {
        open(.signedIn)
        // The panel closes when the window is made another size.
        capture("go-to") {
            let field = app.textFields["goTo.field"]
            if !field.exists { app.typeKey("k", modifierFlags: .command) }
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            app.typeKey("a", modifierFlags: .command)
            app.typeText("co")
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 2))
        }
    }
}
