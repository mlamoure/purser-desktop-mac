import Foundation
import XCTest

/// What macOS writes to disk for the app's windows, read and decrypted by the machine's helper
/// (tests/ui/vm/saved_state.py).
final class SavedFilesTests: WindowsUITestCase {
    /// Signed in, so that there is a token to look for too.
    func testNoPayeeAmountSearchOrTokenIsSaved() throws {
        open("overview", .signedIn)
        expect(front: "Overview")
        var personal: Set<String> = []
        for (key, page) in [
            ("2", "Needs attention"), ("5", "Bills & income"), ("4", "Spending"), ("8", "Accounts"),
            ("3", "Transactions"),
        ] {
            app.typeKey(key, modifierFlags: .command)
            expect(front: page)
            _ = try settled()
            // The test server has no bills.
            selectRow(at: 0.3, ifAny: page == "Bills & income")
            personal.formUnion(try words())
        }
        XCTAssertGreaterThan(personal.count, 40, "the pages show something to look for")
        app.typeKey("f", modifierFlags: .command)
        app.typeText("zebra crossing")
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 2))
        app.typeKey("n", modifierFlags: [.command, .option])
        waitForWindows(2)
        quit()

        let saved = try savedState()
        XCTAssertFalse(saved.contains("# failed"), saved)
        // It would find them: what is meant to be there is.
        XCTAssertTrue(saved.contains("transactions"), "nothing was read:\n\(saved.prefix(3000))")
        XCTAssertFalse(saved.localizedCaseInsensitiveContains("zebra"), "the search")
        for word in personal where saved.contains(word) {
            let line = saved.split(separator: "\n").first { $0.contains(word) } ?? ""
            XCTFail("\(word) is saved: \(line.prefix(200))")
        }
        XCTAssertNil(saved.firstMatch(of: /purser_[a-z]+_/), "a token")
        let token = try XCTUnwrap(app.launchEnvironment["PURSER_TEST_REFRESH_TOKEN"])
        XCTAssertFalse(saved.contains(token) || saved.contains(token.suffix(20)))
    }

    /// The amounts on screen, and the words of the lists' rows.
    private func words() throws -> Set<String> {
        var found: Set<String> = []
        func add(_ element: any XCUIElementSnapshot, inRow: Bool) {
            let texts = [element.label, element.title, element.value as? String ?? ""]
            for text in texts {
                for amount in text.matches(of: /[\d,]+\.\d\d\b/) { found.insert(String(amount.0)) }
                // The first words of a row are its payee, or the name of what it is about.
                if inRow, element.elementType == .staticText, text.count > 6,
                    text.first?.isLetter == true
                {
                    found.insert(text)
                }
            }
            let isRow = element.elementType == .outlineRow || element.elementType == .tableRow
            for child in element.children where child.identifier != "sidebar" {
                add(child, inRow: inRow || isRow)
            }
        }
        add(try app.windows.firstMatch.snapshot(), inRow: false)
        // Words of the app itself, which are names of its columns and kinds too.
        return found.subtracting(["Transactions", "Accounts", "Spending", "Overview", "Budgets"])
    }
}
