import XCTest

final class PerformanceTests: AnalysisUITestCase {
    func testThePeriodAndTheDaysOfOnesOwn() {
        openView("Performance")
        let days = control("performance.days")
        XCTAssertTrue(days.waitForExistence(timeout: 10))
        let first = days.value as? String
        pick("1M", of: period)
        wait("a month") { days.value as? String != first }
        XCTAssertFalse(control("investments.from").exists)
        pick("Custom", of: period)
        wait("two days") {
            control("investments.from").exists && control("investments.to").exists
        }
        pick("3M", of: period)
        wait("no days") {
            !control("investments.from").exists && days.value as? String == first
        }
    }

    func testBenchmarksAreAddedAndRemoved() throws {
        openView("Performance")
        let add = control("performance.add")
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        try auditNames()
        add.click()
        app.menuItems["Your target mix"].firstMatch.click()
        wait("the notice") { text("No target mix for All accounts.").exists }
        // Two are the most there can be.
        XCTAssertFalse(add.exists)
        let remove = window.buttons["Stop comparing with SPY"].firstMatch
        remove.click()
        wait("one is left") { !remove.exists && add.exists }
        show(breakdown)
        wait("what the blend is compared with") {
            text("The target mix compares the whole scope, not each row.").exists
        }
        window.buttons["Stop comparing with Your target mix"].firstMatch.click()
        wait("nothing") { text("Against the market").exists }
    }

    func testTheNoticeLeadsToTheTarget() {
        openView("Performance")
        XCTAssertTrue(control("performance.add").waitForExistence(timeout: 10))
        control("performance.add").click()
        app.menuItems["Your target mix"].firstMatch.click()
        let link = window.descendants(matching: .any)["Set a Target…"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        link.click()
        XCTAssertTrue(mix.waitForExistence(timeout: 10))
    }

    /// Without the pointer once the table has the keyboard.
    func testTheBreakdownIsSwitchedAndOpened() {
        openView("Performance")
        let grouping = control("performance.grouping")
        show(grouping)
        pick("Asset Class", of: grouping)
        XCTAssertTrue(row("US stocks", in: breakdown).waitForExistence(timeout: 10))
        pick("Tax Type", of: grouping)
        XCTAssertTrue(row("Taxable", in: breakdown).waitForExistence(timeout: 10))
        pick("Holding", of: grouping)
        XCTAssertTrue(row("EXCO", in: breakdown).waitForExistence(timeout: 10))
        pick("Account", of: grouping)
        let account = row("Index Brokerage", in: breakdown)
        XCTAssertTrue(account.waitForExistence(timeout: 10))
        XCTAssertTrue(account.label.contains("Value now $"), account.label)
        show(account)
        account.click()
        app.typeKey(.return, modifierFlags: [])
        wait("its page") { isInFront("Index Brokerage") }
    }

    /// The arrow keys read the chart, and VoiceOver has the same words.
    func testTheChartFromTheKeyboard() {
        openView("Performance")
        let chart = window.images.matching(identifier: "chart").firstMatch
        XCTAssertTrue(chart.waitForExistence(timeout: 10))
        let summary = chart.label
        XCTAssertTrue(summary.contains("starting value plus money added"), summary)
        pick("Growth %", of: control("performance.mode"))
        wait("growth") {
            window.images.matching(identifier: "chart").firstMatch.label
                .contains("Growth of your investments")
        }
        read(chart, saying: "Your investments")
    }
}

final class AllocationTests: AnalysisUITestCase {
    func testAClassOpensToItsHoldings() throws {
        openView("Allocation")
        let stocks = row("US stocks", in: mix)
        XCTAssertTrue(stocks.waitForExistence(timeout: 10))
        try auditNames()
        XCTAssertTrue(stocks.label.contains("Share 47.9%"), stocks.label)
        let bar = control("allocation.bar.Asset mix")
        XCTAssertTrue(bar.label.hasPrefix("Asset mix: US stocks 47.9%"), bar.label)
        stocks.click()
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertTrue(row("EXTM", in: mix).waitForExistence(timeout: 5))
        app.typeKey(.leftArrow, modifierFlags: [])
        wait("closed") { !row("EXTM", in: mix).exists }
        let choice = control("allocation.location")
        show(choice)
        pick("By Account Group", of: choice)
        wait("the groups") { row("US stocks", in: location).label.contains("Retirement") }
    }

    func testATargetIsSetAndClearedAndNinetyNineIsRefused() {
        openView("Allocation")
        XCTAssertTrue(row("US stocks", in: mix).waitForExistence(timeout: 10))
        choose("Account", "Holdings", "Set Target…")
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        let save = sheet.buttons["Save"].firstMatch
        XCTAssertFalse(save.isEnabled)
        type([("us_stocks", "55"), ("international_stocks", "25"), ("bonds", "15"), ("cash", "4")])
        wait("99%") { text("99.0%, not 100%").exists }
        XCTAssertFalse(save.isEnabled)
        type([("cash", "5")])
        wait("100%") { save.isEnabled }
        save.click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
        wait("the drift in words") {
            row("US stocks", in: mix).label.contains("Drift minus 7.1 points")
        }
        XCTAssertTrue(control("allocation.bar.Target").exists)
        control("allocation.target").click()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        sheet.buttons["Clear Target"].firstMatch.click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
        wait("no target") { !control("allocation.bar.Target").exists }
    }

    func testAHoldingIsClassified() {
        openView("Allocation")
        let button = control("allocation.classify.EXOL")
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        show(button)
        button.click()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertFalse(sheet.buttons["Save"].isEnabled)
        sheet.radioButtons["A blend"].click()
        XCTAssertTrue(share("bonds").waitForExistence(timeout: 5))
        type([("us_stocks", "60"), ("bonds", "40")])
        sheet.buttons["Save"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
        wait("it is classified") { !button.exists }
    }
}
