import XCTest

/// The tasks a person does most, from start to end with the keyboard alone. The keys and what
/// VoiceOver has to read after each are kept with the results, as "spoken--…".
final class KeyboardTaskTests: KeyboardUITestCase {
    private var window: XCUIElement { app.windows.firstMatch }
    private var sheet: XCUIElement { window.sheets.firstMatch }
    private var popover: XCUIElement { app.popovers.firstMatch }

    private var register: XCUIElement {
        window.outlines.matching(NSPredicate(format: "identifier BEGINSWITH 'register.'"))
            .firstMatch
    }

    private func cell(_ text: String, in table: XCUIElement? = nil) -> XCUIElement {
        (table ?? register).staticTexts.matching(NSPredicate(format: "value == %@", text))
            .firstMatch
    }

    /// The field with this name in the row that is edited or in the split's lines.
    private func field(_ label: String) -> XCUIElement {
        window.descendants(matching: .any).matching(
            NSPredicate(
                format: "label == %@ AND elementType IN %@", label,
                [XCUIElement.ElementType.textField, .comboBox, .datePicker].map(\.rawValue))
        ).firstMatch
    }

    private func replace(_ text: String) {
        app.typeKey("a", modifierFlags: .command)
        type(text)
    }

    /// Opens an account and goes to its rows.
    private func openRegister() {
        launch(.synthetic, page: "account:Joint Checking")
        see(cell("Alder Studio Rentals"), "rows")
        tab(to: register)
    }

    /// Types a payee's name until its row is selected.
    private func select(_ payee: String, file: StaticString = #filePath, line: UInt = #line) {
        type(payee)
        wait("\(payee) is selected", file: file, line: line) {
            reading()?.words.contains(payee) == true
        }
    }

    // MARK: Connecting

    func testConnectingAndSigningIn() throws {
        launch(.connect)
        let connect = app.windows.firstMatch
        let link = connect.textFields["connect.link"]
        see(link, "field for the link")
        wait("the field has the keyboard") { hasKeyboard(link) }
        note("the window opens")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(suite.link, forType: .string)
        press("v", .command)
        press(.return)
        let trust = connect.sheets.firstMatch.buttons["connect.trust"]
        see(trust, "question", seconds: 20)
        note("the question")
        tab(to: trust, limit: 6)
        press(.space)
        let signIn = connect.descendants(matching: .any)["connect.signIn"].firstMatch
        see(signIn, "sign-in")
        tab(to: signIn, limit: 8)
        press(.space)
        let copy = connect.descendants(matching: .any)["connect.copySignInLink"].firstMatch
        see(copy, "copy", seconds: 20)
        // The browser came to the front.
        app.activate()
        tab(to: copy, limit: 8)
        press(.space)
        try completeCopiedSignIn()
        see(app.windows["main"], "main window", seconds: 30)
        note("signed in")
    }

    // MARK: Transactions

    func testAddingATransaction() {
        openRegister()
        press("n", .command)
        wait("Payee has the keyboard") { hasKeyboard(field("Payee")) }
        type("Fourth Coffee")
        press(.tab)
        type("Coffee (Food & drink)")
        press(.tab)
        type("4.75")
        press(.return)
        gone(field("Payee"), "the row's fields")
        see(cell("Fourth Coffee"), "the new row")
        wait("the row has the keyboard") {
            hasKeyboard(register) && reading()?.words.contains("Fourth Coffee") == true
        }
        note("saved")
    }

    func testEditingATransaction() {
        openRegister()
        select("Wingtip")
        press(.return)
        see(field("Amount"), "fields")
        for _ in 0..<8 where !hasKeyboard(field("Amount")) { press(.tab) }
        replace("-39.40")
        for _ in 0..<4 where !hasKeyboard(field("Memo")) { press(.tab) }
        replace("Paint")
        press(.return)
        gone(field("Memo"), "the row's fields")
        see(cell("-$39.40"), "the new amount")
        wait("the row has the keyboard") {
            hasKeyboard(register) && reading()?.words.contains("Wingtip") == true
        }
        note("saved")
    }

    func testSplittingATransaction() {
        openRegister()
        // Typing goes on from one row of that name to the next; the split that was recorded is the
        // newest one's.
        select("Northwind")
        for _ in 0..<40 where reading()?.words.contains("December 22, 2026") != true {
            press(.upArrow)
        }
        press("l", [.command, .option])
        let save = window.buttons["Save Split"]
        see(save, "split")
        note("the split opens")
        // It opens with two lines; the row needs three.
        tab(to: window.buttons["Add Line"])
        press(.space)
        see(field("Line 3 amount"), "third line")
        let lines = [
            ("Groceries", "-50.00"), ("Shopping", "-20.00"), ("Coffee (Food & drink)", "-14.12"),
        ]
        for (place, (category, amount)) in lines.enumerated() {
            let name = field("Line \(place + 1) category or account")
            // The first line is before the one that was added last.
            tab(to: name, place == 0 ? .shift : [])
            replace(category)
            tab(to: field("Line \(place + 1) amount"))
            replace(amount)
        }
        press(.tab)
        wait("the lines add up") { save.isEnabled }
        tab(to: save)
        press(.space)
        gone(save, "the split's fields")
        wait("the row has the keyboard") {
            hasKeyboard(register) && reading()?.words.contains("Northwind") == true
        }
        press(.rightArrow)
        press(.downArrow)
    }

    /// The sheet lists more transactions than it has room for, and nothing in the list is a control.
    func testReadingALongListInASheet() {
        // Rows that can all take a category, which a transfer or a split among them would prevent.
        launch(
            .synthetic, page: "transactions?q=coffee",
            environment: ["PURSER_SYNTHETIC_ROWS": "60"])
        let list = window.outlines["Transactions"]
        see(cell("Contoso Coffee", in: list), "rows")
        tab(to: list)
        press(.downArrow)
        press(.downArrow, .shift, times: 11)
        press("l", .command)
        see(sheet, "sheet")
        let changes = sheet.groups["Changes"].firstMatch
        see(changes, "list of changes")
        let start = changes.frame.minY
        for _ in 0..<12 where changes.frame.minY == start {
            press(.tab)
            press(.end)
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.5))
        }
        XCTAssertLessThan(changes.frame.minY, start, "End does not go to the list's end")
        press(.home)
        wait("Home goes back to its start") { changes.frame.minY == start }
        press(.pageDown)
        wait("Page Down goes on") { changes.frame.minY < start }
        attach(window, as: "keyboard--long list")
        press(.escape)
        gone(sheet, "sheet")
    }

    func testConfirmingAMatch() {
        openRegister()
        select("CDR")
        // Until then a space belongs to the name that is typed.
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1.5))
        press(.space)
        see(popover, "preview")
        note("the preview")
        press(.escape)
        gone(popover, "the preview")
        wait("the row has the keyboard") { hasKeyboard(register) }
        press(.return, .command)
        see(cell("Cedar Workshops"), "the matched row")
        note("matched")
    }

    // MARK: Bills and budgets

    func testPayingABill() {
        launch(.synthetic, page: "overview")
        see(window, "window")
        press("2", .command)
        let list = window.tables["attention.list"]
        see(list, "list")
        tab(to: list, limit: 14)
        select("Wingtip Hardware")
        press(.return)
        see(sheet, "sheet")
        note("the sheet")
        press(.tab)
        press(.return)
        gone(sheet, "the sheet")
        wait("the list has the keyboard") { hasKeyboard(list) }
        note("paid")
    }

    func testMarkingAnOccurrencePaidFromTheMenuBar() {
        openRegister()
        chooseByKeys("View", "Upcoming")
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 2))
        tab(to: register)
        press(.downArrow)
        chooseByKeys("Transaction", "Mark Paid")
        see(sheet, "sheet")
        note("the sheet")
        press(.escape)
        gone(sheet, "the sheet")
        wait("the row has the keyboard") { hasKeyboard(register) }
    }

    func testChangingABudgetAmount() throws {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM"
        let prefix = "Suite Budget Keys "
        defer { try? control(.named("budgets-cleanup", ["prefix": prefix])) }
        let made = try server.control(
            .named(
                "budget",
                [
                    "name": prefix + "\(Int.random(in: 1000...9999))",
                    "starts_on": format.string(from: Date()) + "-01",
                ]))
        let id = try XCTUnwrap(made["id"] as? String)
        launch(.signedIn, page: "budgets?budget_id=\(id)")
        let table = app.outlines["budgets"]
        see(cell("$300.00", in: table), "the lines")
        tab(to: table)
        select("Groceries")
        press(.return)
        see(table.textFields["budgets.amount"], "field")
        replace("310.5")
        press(.return)
        see(cell("$310.50", in: table), "the new amount")
        wait("the row has the keyboard") {
            hasKeyboard(table) && reading()?.words.contains("Groceries") == true
        }
        note("saved")
    }

    // MARK: The agent and files

    func testAskingTheAgent() {
        launch(.synthetic, page: "accounts")
        let list = window.outlines["Accounts"]
        see(list, "list")
        tab(to: list)
        press("a", [.command, .shift])
        let question = app.textViews["ask.text"]
        see(question, "question")
        wait("the question has the keyboard") { hasKeyboard(question) }
        type("Is this usual?")
        press(.return, .command)
        gone(question, "the question")
        wait("the list has the keyboard") { hasKeyboard(list) }
        let answer = window.descendants(matching: .any)["agent.suggestion"].firstMatch
        see(answer, "answer", seconds: 20)
        note("answered")
        XCTAssertTrue(hasKeyboard(list), "the answer leaves the keyboard where it is")
        // The pane is reached and left again.
        tab(to: window.textViews["agent.composer"])
    }

    func testExporting() {
        launch(.synthetic, page: "accounts", environment: ["PURSER_SYNTHETIC_ROWS": "40"])
        see(window.outlines["Accounts"], "list")
        press("e", [.command, .shift])
        see(sheet.buttons["Save"], "save panel", seconds: 20)
        note("the save panel")
        replace("purser-keys-\(UUID().uuidString.prefix(8))")
        press(.return)
        gone(sheet, "the save panel")
        XCTAssertEqual(app.sheets.count, 0, "no alert")
    }
}
