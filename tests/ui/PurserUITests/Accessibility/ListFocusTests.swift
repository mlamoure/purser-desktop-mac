import XCTest

/// A click on a row gives its list the keyboard. On macOS 27 a list can show the row as selected and
/// leave the keyboard where it was.
final class ListFocusTests: KeyboardUITestCase {
    private func click(in page: String, scene: String? = nil) {
        launch(.synthetic, page: page, scene: scene, environment: ["PURSER_SYNTHETIC_ROWS": "60"])
        let window = app.windows.firstMatch
        let isList = NSPredicate(
            format: "elementType IN %@ AND identifier != 'sidebar'",
            [XCUIElement.ElementType.table, .outline].map(\.rawValue))
        let list = window.descendants(matching: .any).matching(isList).firstMatch
        see(list, "list on \(page)")
        let row = list.descendants(matching: .any).matching(
            NSPredicate(
                format: "elementType IN %@",
                [XCUIElement.ElementType.tableRow, .outlineRow].map(\.rawValue))
        ).element(boundBy: 1)
        see(row, "row on \(page)")
        // Not on a chip further along, which opens its question.
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.2)).click()
        wait("\(page): the list has the keyboard") { hasKeyboard(list) }
        note("a click on \(page)")
    }

    func testAClickGivesTheListTheKeyboard() {
        continueAfterFailure = true
        for page in [
            "attention", "transactions", "bills", "budgets", "accounts", "account:Joint Checking",
            "account:Example Card",
        ] {
            click(in: page)
        }
        click(in: "investments", scene: "investments")
        click(in: "account:Index Brokerage", scene: "investments")
    }
}
