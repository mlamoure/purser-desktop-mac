import XCTest

/// The two views beside the web's.
final class AnalysisCaptureTests: AnalysisUITestCase {
    func testPerformance() {
        openView("Performance", start: .signedIn)
        pause(4)
        capture("performance")
    }

    func testPerformanceTables() {
        openView("Performance", start: .signedIn)
        pause(4)
        capture("performance-tables") {
            show(control("performance.grouping"))
            show(row("Total", in: breakdown))
            pause(1)
        }
    }

    func testAllocation() {
        openView("Allocation", start: .signedIn)
        XCTAssertTrue(row("US stocks", in: mix).waitForExistence(timeout: 10))
        clearTarget()
        pause(1)
        capture("allocation") {
            scrollToTop()
            pause(1)
        }
    }

    func testAllocationHistory() {
        openView("Allocation", start: .signedIn)
        pause(4)
        capture("allocation-history") {
            show(window.images.matching(identifier: "chart").firstMatch)
            pause(1)
        }
    }

    /// The target stays on the synthetic server, where the web's page then finds it.
    func testTarget() {
        openView("Allocation", start: .signedIn)
        XCTAssertTrue(row("US stocks", in: mix).waitForExistence(timeout: 10))
        setTarget()
        pause(1)
        capture("allocation-target") {
            scrollToTop()
            pause(1)
        }
    }

    /// The web's page has its own form for a first target only where there is none.
    func testTargetSheet() {
        openView("Allocation", start: .signedIn)
        XCTAssertTrue(row("US stocks", in: mix).waitForExistence(timeout: 10))
        clearTarget()
        scrollToTop()
        choose("Account", "Holdings", "Set Target…")
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        type([("us_stocks", "55"), ("international_stocks", "25"), ("bonds", "15"), ("cash", "4")])
        capture("allocation-target-sheet")
    }
}
