import XCTest

/// Both views without the pointer: Tab goes to every control, and keys work it.
final class AnalysisKeyboardTests: AnalysisUITestCase {
    /// ⇧⌘] goes from Holdings to the view.
    private func goToView(_ steps: Int) {
        launch(.synthetic, page: "investments", scene: "investments")
        XCTAssertTrue(window.waitForExistence(timeout: 30))
        // The app remembers which view an earlier test left open.
        for _ in 0..<4 { app.typeKey("[", modifierFlags: [.command, .shift]) }
        for _ in 0..<steps { app.typeKey("]", modifierFlags: [.command, .shift]) }
        XCTAssertTrue(period.waitForExistence(timeout: 30))
    }

    private func press(_ key: XCUIKeyboardKey) { app.typeKey(key, modifierFlags: []) }

    private func pressButton(_ button: XCUIElement) {
        tab(to: button)
        press(.space)
    }

    /// The arrows go along the segments, from the chosen one, and Space chooses.
    private func pickByKey(_ title: String, of control: XCUIElement) {
        tab(to: control, or: control.radioButtons)
        let segments = control.radioButtons.allElementsBoundByIndex
        guard let new = segments.firstIndex(where: { $0.label == title }),
            let old = segments.firstIndex(where: { $0.value as? Int == 1 })
        else { return XCTFail("\(title) is not in \(segments.map(\.label))") }
        for _ in 0..<abs(new - old) { press(new > old ? .rightArrow : .leftArrow) }
        press(.space)
        wait(title) { control.radioButtons[title].firstMatch.value as? Int == 1 }
    }

    func testPerformanceWithoutThePointer() {
        goToView(1)
        let days = control("performance.days")
        XCTAssertTrue(days.waitForExistence(timeout: 10))
        pickByKey("1M", of: period)
        let month = days.value as? String
        pickByKey("3M", of: period)
        wait("three months") { days.value as? String != month }

        let add = control("performance.add")
        pressButton(add)
        app.typeText("Your")
        press(.return)
        wait("the notice") { text("No target mix for All accounts.").exists }
        pressButton(window.buttons["Stop comparing with Your target mix"].firstMatch)
        wait("one is left") { add.exists }

        pickByKey("Growth %", of: control("performance.mode"))
        let chart = window.images.matching(identifier: "chart").firstMatch
        wait("growth") { chart.label.contains("Growth of your investments") }
        read(chart, saying: "Your investments")

        pickByKey("Holding", of: control("performance.grouping"))
        wait("the holdings") { row("EXCO", in: breakdown).exists }
        pickByKey("Account", of: control("performance.grouping"))
        wait("the accounts") { row("Index Brokerage", in: breakdown).exists }
        tab(to: breakdown)
        app.typeText("Index")
        press(.return)
        wait("its page") { isInFront("Index Brokerage") }
    }

    func testAllocationWithoutThePointer() {
        goToView(2)
        XCTAssertTrue(row("US stocks", in: mix).waitForExistence(timeout: 10))
        tab(to: mix)
        app.typeText("US")
        press(.rightArrow)
        wait("its holdings") { row("EXTM", in: mix).exists }
        press(.leftArrow)
        wait("closed") { !row("EXTM", in: mix).exists }

        pressButton(control("allocation.target"))
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        for (name, share) in [
            ("us_stocks", "55"), ("international_stocks", "25"), ("bonds", "15"), ("cash", "5"),
        ] {
            tab(to: self.share(name))
            app.typeText(share)
        }
        wait("100%") { sheet.buttons["Save"].firstMatch.isEnabled }
        press(.return)
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
        wait("the drift") { row("US stocks", in: mix).label.contains("Drift minus 7.1 points") }
        pressButton(control("allocation.target"))
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        pressButton(sheet.buttons["Clear Target"].firstMatch)
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
        wait("no target") { !control("allocation.bar.Target").exists }

        let classify = control("allocation.classify.EXOL")
        pressButton(classify)
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        let first = sheet.radioButtons["All US stocks"].firstMatch
        tab(to: first)
        press(.space)
        wait("a choice") { first.value as? Int == 1 }
        press(.downArrow)
        wait("the next") { first.value as? Int == 0 }
        press(.upArrow)
        wait("the first again") { first.value as? Int == 1 }
        XCTAssertTrue(sheet.buttons["Save"].firstMatch.isEnabled)
        press(.return)
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
        wait("it is classified") { !classify.exists }

        pickByKey("By Account Group", of: control("allocation.location"))
        wait("the groups") { row("US stocks", in: location).label.contains("Retirement") }
        let chart = window.images.matching(identifier: "chart").firstMatch
        read(chart, saying: "US stocks")
    }
}
