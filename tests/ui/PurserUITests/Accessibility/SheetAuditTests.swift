import XCTest

/// The check of the sheets, questions and popovers behind the menu bar, most of which no capture
/// shows. Every command that asks something first ends in "…", so each of those is chosen on the pages
/// that offer it, and what comes up is checked and left with Escape. Nothing is ever confirmed.
final class SheetAuditTests: PurserUITestCase {
    private struct Command: Hashable {
        let path: [String]
    }

    /// They open a window or a panel of the system's, or have a test of their own.
    private static let others: Set<String> = [
        "Settings…", "Check for Updates…", "Connect to a Server…", "Import…", "Export…",
        "Page Setup…", "Print…", "Find…", "Search Every Account…", "Customize Toolbar…", "Go To…",
        "Connect an Agent…", "Report a Problem…", "Share…",
        // They open the agent's pane, which has captures of its own.
        "Ask About Selection…", "Have Agent Change…",
    ]

    /// What an earlier test has checked. The same command on another page brings the same sheet.
    private static var checked: Set<Command> = []

    private var window: XCUIElement { app.windows.firstMatch }

    /// A short register: a question about what is on the screen reads every row there is.
    private func open(_ page: String, scene: String? = nil) {
        continueAfterFailure = true
        launch(.synthetic, page: page, scene: scene, environment: ["PURSER_SYNTHETIC_ROWS": "60"])
        XCTAssertTrue(window.waitForExistence(timeout: 15), page)
        // The lists and the charts come after the window.
        wait(4)
    }

    private func wait(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds))
    }

    /// The commands of a menu that ask something and can be chosen now.
    private func offered(in menu: String) -> [Command] {
        let item = app.menuBars.menuBarItems[menu]
        item.click()
        defer { app.typeKey(.escape, modifierFlags: []) }
        guard let shot = try? item.snapshot() else { return [] }
        var found: [Command] = []
        func add(_ element: any XCUIElementSnapshot, _ path: [String]) {
            for child in element.children {
                guard child.elementType == .menuItem else {
                    add(child, path)
                    continue
                }
                let own = path + [child.title]
                if child.title.hasSuffix("…"), child.isEnabled, !Self.others.contains(child.title) {
                    found.append(Command(path: own))
                }
                add(child, own)
            }
        }
        add(shot, [menu])
        return found
    }

    private func choose(_ command: Command) {
        let bar = app.menuBars.menuBarItems[command.path[0]]
        bar.click()
        var item = bar
        for title in command.path.dropFirst() {
            item = item.menuItems[title].firstMatch
            guard item.exists, item.isEnabled else {
                for _ in command.path { app.typeKey(.escape, modifierFlags: []) }
                return
            }
            item.click()
        }
    }

    private var shown: XCUIElement? {
        [app.sheets.firstMatch, app.dialogs.firstMatch, app.popovers.firstMatch].first(
            where: \.exists)
    }

    /// Checks what each command of these menus brings up, once.
    private func check(_ menus: [String]) {
        var said: [String] = []
        for command in menus.flatMap(offered) where !Self.checked.contains(command) {
            choose(command)
            let end = Date(timeIntervalSinceNow: 4)
            while shown == nil, Date() < end { wait(0.2) }
            guard shown != nil else {
                said.append("\(command.path.joined(separator: " > ")): nothing to check")
                app.typeKey(.escape, modifierFlags: [])
                continue
            }
            Self.checked.insert(command)
            said.append(command.path.joined(separator: " > "))
            // What a sheet asks the server for.
            wait(1.5)
            let name = command.path.joined(separator: " ").replacing("…", with: "")
            attach(window, as: "sheet--\(name)")
            checkAccessibility("sheet \(name)")
            for _ in 0..<3 where shown != nil {
                app.typeKey(.escape, modifierFlags: [])
                wait(1)
            }
            guard shown == nil else {
                XCTFail("Escape does not leave \(name)")
                break
            }
        }
        keep(said.joined(separator: "\n"), as: "commands--\(menus.joined(separator: " "))")
    }

    /// Selects a row of the page's own list, the one with the most rows, or all from the first to it.
    private func select(_ row: Int, fromFirst: Bool = false) -> Bool {
        let lists =
            window.tables.allElementsBoundByIndex
            + window.outlines.allElementsBoundByIndex.filter { $0.identifier != "sidebar" }
        let rows = lists.map { list in
            let own = list.tableRows
            return own.count > 0 ? own : list.outlineRows
        }
        guard let most = rows.max(by: { $0.count < $1.count }), most.count > row else {
            return false
        }
        func click(_ row: Int) -> Bool {
            let one = most.element(boundBy: row)
            guard one.isHittable else { return false }
            one.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).click()
            return true
        }
        if fromFirst {
            guard click(0) else { return false }
            var isDone = false
            XCUIElement.perform(withKeyModifiers: .shift) { isDone = click(row) }
            guard isDone else { return false }
        } else if !click(row) {
            return false
        }
        wait(1)
        return true
    }

    func testRegisters() {
        open("transactions")
        check(["File", "View"])
        for row in [0, 1, 3, 5, 8, 12] where select(row) { check(["Transaction"]) }
        // What several rows ask together, when each of them can take a category.
        open("transactions?q=coffee")
        Self.checked = Self.checked.filter { $0.path[0] != "Transaction" }
        if select(2, fromFirst: true) { check(["Transaction"]) }
    }

    func testAccounts() {
        for page in ["account:Joint Checking", "account:Savings", "account:Example Card"] {
            open(page)
            check(["Account"])
            for row in [0, 2, 4] where select(row) { check(["Transaction"]) }
        }
    }

    func testLoanAndProperty() {
        for name in ["Mortgage", "Family Loan", "Example Credit Line", "Home", "Example Car"] {
            open("account:\(name)", scene: "loans")
            check(["Account"])
            if select(0) { check(["Transaction"]) }
        }
    }

    func testInvestments() {
        open("account:Index Brokerage", scene: "investments")
        check(["Account"])
        for row in [0, 1] where select(row) { check(["Account", "Transaction"]) }
    }

    func testBillsAndBudgets() {
        open("bills")
        for row in [0, 1, 3, 6] where select(row) { check(["Transaction"]) }
        open("budgets")
        check(["File"])
        for row in [1, 3] where select(row) { check(["File", "Transaction"]) }
    }

    func testNeedsAttention() {
        open("attention")
        for row in [1, 3, 6, 9] where select(row) { check(["Transaction"]) }
    }
}
