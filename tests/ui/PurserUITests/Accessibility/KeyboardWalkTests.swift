import XCTest

/// Tab goes once around each page: every stop says what it is and is in sight, and the way ends
/// where it began.
final class KeyboardWalkTests: KeyboardUITestCase {
    private struct Stop: Equatable {
        let words: String
        let frame: CGRect

        /// The same control, though the page may have scrolled since.
        func isAlso(_ other: Stop) -> Bool {
            words == other.words && frame.minX == other.frame.minX
                && frame.size == other.frame.size
        }
    }

    /// Goes around the front window with Tab, or a sheet on it.
    private func walk(_ screen: String, file: StaticString = #filePath, line: UInt = #line) {
        var stops: [Stop?] = []
        // The system tells VoiceOver that a small triangle that opens something has the keyboard, and
        // leaves out the mark that is read here.
        var triangles = app.windows.firstMatch.disclosureTriangles.allElementsBoundByIndex
            .filter { !$0.label.isEmpty }.count
        var problems: [String] = []
        let window = app.windows.firstMatch.frame
        for _ in 0..<70 {
            app.typeKey(.tab, modifierFlags: [])
            let stop = reading().map { Stop(words: $0.words, frame: $0.frame) }
            if let stop, stops.contains(stop) || stops.first??.isAlso(stop) == true { break }
            stops.append(stop)
            guard let stop else {
                triangles -= 1
                if triangles < 0 {
                    problems.append("stop \(stops.count): nothing says that it has the keyboard")
                }
                continue
            }
            if stop.words.isEmpty || !stop.words.contains(",") {
                problems.append("stop \(stops.count) has no name: \(stop)")
            }
            if !stop.frame.intersects(window) {
                problems.append("stop \(stops.count) is out of sight: \(stop)")
            }
        }
        let list = stops.enumerated().map { index, stop in
            let place = stop.map {
                "\(Int($0.frame.minX)),\(Int($0.frame.minY)) \(Int($0.frame.width))x\(Int($0.frame.height))"
            }
            return "\(index + 1). \(stop?.words ?? "(nothing)")  [\(place ?? "")]"
        }
        keep(list.joined(separator: "\n"), as: "stops--\(screen)")
        if stops.count >= 70 { problems.append("Tab does not come back to where it began") }
        XCTAssertEqual(problems, [], screen, file: file, line: line)
    }

    private func open(_ page: String, scene: String? = nil) {
        launch(.synthetic, page: page, scene: scene, environment: ["PURSER_SYNTHETIC_ROWS": "60"])
        see(app.windows.firstMatch, "window")
        // The charts and summaries come after the lists.
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 3))
    }

    func testThePagesOfTheSidebar() {
        continueAfterFailure = true
        for page in [
            "overview", "attention", "transactions", "spending", "bills", "budgets", "accounts",
        ] {
            open(page)
            walk(page)
        }
    }

    func testEveryKindOfAccount() {
        continueAfterFailure = true
        for name in ["Joint Checking", "Savings", "Example Card", "Mortgage", "Home"] {
            open("account:\(name)")
            walk(name)
        }
        open("account:Index Brokerage", scene: "investments")
        walk("Index Brokerage")
    }

    func testInvestments() {
        continueAfterFailure = true
        open("investments", scene: "investments")
        // The app remembers which view an earlier test left open.
        for _ in 0..<4 { app.typeKey("[", modifierFlags: [.command, .shift]) }
        for view in ["holdings", "performance", "allocation", "tax"] {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 3))
            walk("investments-\(view)")
            app.typeKey("]", modifierFlags: [.command, .shift])
        }
        open("holding:Retirement Plan:EXTM", scene: "investments")
        walk("holding")
    }

    func testSettings() {
        continueAfterFailure = true
        open("overview")
        app.typeKey(",", modifierFlags: .command)
        for pane in [
            "Overview", "General", "Connections", "Categories", "Rules", "Market Data",
            "Agents & API", "Devices", "Users", "Security",
        ] {
            let button = app.toolbars.buttons[pane].firstMatch
            guard button.waitForExistence(timeout: 5) else {
                XCTFail("no pane \(pane)")
                continue
            }
            button.click()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 2))
            walk("settings-\(pane)")
        }
    }

    func testSheets() {
        continueAfterFailure = true
        open("bills")
        app.typeKey("n", modifierFlags: [.command, .shift])
        see(app.sheets.firstMatch, "sheet")
        walk("schedule-sheet")
        open("account:Joint Checking")
        app.typeKey("n", modifierFlags: .command)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey("a", modifierFlags: [.command, .option])
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 2))
        walk("agent-pane")
    }
}
