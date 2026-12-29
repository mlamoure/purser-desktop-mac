import Foundation
import XCTest

/// Quits the app and starts it again, and compares its windows before and after by all that
/// VoiceOver finds in them: every element on screen with its words, its state and its place.
class WindowsUITestCase: PurserUITestCase {
    /// What an earlier launch was started with, for the next one to be the same.
    private var scene: String?
    private var mode = StartMode.synthetic

    /// Opens a page in one window. The synthetic app keeps its preferences in memory: what comes back
    /// after a quit comes from the window's own state.
    ///
    /// Told to ignore the windows of the last run, macOS does not save those of this one either. So
    /// each test here leaves no window behind instead.
    func open(_ page: String, _ mode: StartMode = .synthetic, scene: String? = nil) {
        (self.scene, self.mode) = (scene, mode)
        restoresWindows = true
        launch(mode, page: page, scene: scene, environment: ["PURSER_SYNTHETIC_ROWS": "120"])
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 20))
    }

    override func tearDown() async throws {
        if app != nil { leaveNoWindow() }
        try await super.tearDown()
    }

    func leaveNoWindow() {
        if app.state != .runningForeground {
            app.terminate()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 2))
            reopen()
        }
        for _ in 0..<12 where app.windows.count > 0 {
            app.typeKey(.escape, modifierFlags: [])
            app.typeKey("w", modifierFlags: .command)
        }
        app.typeKey("q", modifierFlags: .command)
        _ = app.wait(for: .notRunning, timeout: 10)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
    }

    func quit() {
        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 15), "it quits")
        // A launch in the same moment is now and then lost, and XCTest waits for it without end.
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 2))
    }

    /// Starts it again with the windows it had.
    func reopen(environment: [String: String] = [:]) {
        restoresWindows = true
        launch(
            mode, scene: scene,
            environment: ["PURSER_SYNTHETIC_ROWS": "120"].merging(environment) { $1 })
    }

    /// Goes through a quit with the front window, once `change` made it another than the page opens
    /// with, and says what is not as it was.
    func comesBack(
        _ page: String, scene: String? = nil, file: StaticString = #filePath, line: UInt = #line,
        change: () -> Void
    ) throws {
        open(page, scene: scene)
        let new = try settled()
        // There and back, so that the window has a way forward.
        app.typeKey(page.hasPrefix("spending") ? "6" : "4", modifierFlags: .command)
        wait("another page") { app.windows.firstMatch.toolbars.buttons["Back"].isEnabled }
        app.typeKey("[", modifierFlags: .command)
        wait("the way forward") { app.windows.firstMatch.toolbars.buttons["Forward"].isEnabled }
        arrange()
        change()
        let before = try settled()
        XCTAssertNotEqual(new, before, "nothing was changed", file: file, line: line)
        attach("before")
        quit()
        let saved = XCTAttachment(string: try savedState())
        saved.name = "saved"
        add(saved)
        reopen()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 20), file: file, line: line)
        try expect(before, file: file, line: line)
        attach("after")
    }

    /// Waits until the front window looks like `before`, and says where it does not.
    func expect(
        _ before: [String], file: StaticString = #filePath, line: UInt = #line
    ) throws {
        var after: [String] = []
        let end = Date(timeIntervalSinceNow: 20)
        repeat {
            after = try picture()
            if after == before { return }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.5))
        } while Date() < end
        attach("not as before")
        let changes = after.difference(from: before)
        let lost = changes.removals.compactMap { change -> String? in
            if case .remove(_, let words, _) = change { "- \(words)" } else { nil }
        }
        let new = changes.insertions.compactMap { change -> String? in
            if case .insert(_, let words, _) = change { "+ \(words)" } else { nil }
        }
        XCTFail(
            "not as it was:\n" + (lost.prefix(25) + new.prefix(25)).joined(separator: "\n"),
            file: file, line: line)
    }

    // MARK: What a window looks like

    /// Once two pictures in a row are the same.
    func settled() throws -> [String] {
        var last = try picture()
        let end = Date(timeIntervalSinceNow: 20)
        while Date() < end {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.6))
            let now = try picture()
            if now == last, !now.contains(where: { $0.contains("Loading") }) { return now }
            last = now
        }
        XCTFail("the window does not come to rest")
        return last
    }

    func picture(of window: XCUIElement? = nil) throws -> [String] {
        let whole = try (window ?? app.windows.firstMatch).snapshot()
        var lines: [String] = []
        func add(_ element: any XCUIElementSnapshot, above end: CGFloat) {
            guard element.frame.intersects(whole.frame) || element.frame.isEmpty else { return }
            switch element.elementType {
            // Bars come and go with the pointer.
            case .scrollBar, .valueIndicator, .touchBar: return
            default: break
            }
            // The time of the last sync goes on.
            if element.identifier.hasPrefix("sidebar.") { return }
            let value = (element.value as? String).map { String($0.prefix(80)) } ?? ""
            var words = [
                "\(element.elementType.rawValue)", element.identifier, element.label,
                element.title, value,
            ].filter { !$0.isEmpty && !$0.hasPrefix("_NS:") }
            if element.isSelected { words.append("selected") }
            if !element.isEnabled { words.append("disabled") }
            var frame = element.frame
            // On macOS 26 a table may or may not count the space under its last row that its scroll
            // view does not show.
            if [.table, .outline].contains(element.elementType) {
                frame.size.height = min(frame.maxY, end) - frame.minY
            }
            words.append(
                "at \(Int(frame.minX.rounded())) \(Int(frame.minY.rounded()))"
                    + " \(Int(frame.width.rounded()))x\(Int(frame.height.rounded()))")
            lines.append(words.joined(separator: " | "))
            let end = element.elementType == .scrollView ? min(end, element.frame.maxY) : end
            for child in element.children { add(child, above: end) }
        }
        add(whole, above: .infinity)
        return lines
    }

    func attach(_ name: String) {
        let picture = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    // MARK: Changing it

    /// What every window can have: a size, the agent's pane and a folded group of accounts.
    func arrange() {
        let window = app.windows.firstMatch
        resize(window, to: CGSize(width: 1330, height: 740))
        app.typeKey("a", modifierFlags: [.command, .option])
        let agent = window.descendants(matching: .any)["agent.heading"].firstMatch
        XCTAssertTrue(agent.waitForExistence(timeout: 5))
        let group = window.outlines["sidebar"].disclosureTriangles.firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 10))
        click(group)
    }

    func click(_ element: XCUIElement, x: CGFloat = 0.5, y: CGFloat = 0.5) {
        element.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).click()
    }

    func choose(_ path: String..., file: StaticString = #filePath, line: UInt = #line) {
        app.menuBars.menuBarItems[path[0]].click()
        // Each step only in the menu of the one before: two menus can hold the same word.
        var item = app.menuBars.menuBarItems[path[0]]
        for (index, name) in path.enumerated().dropFirst() {
            item = item.menuItems[name].firstMatch
            guard item.waitForExistence(timeout: 5) else {
                return XCTFail("no \(path.joined(separator: " > "))", file: file, line: line)
            }
            if index < path.count - 1 { item.hover() }
        }
        XCTAssertTrue(
            item.isEnabled, "\(path.joined(separator: " > ")) is off", file: file, line: line)
        item.click()
    }

    /// The page's list: the largest one beside the sidebar.
    var list: XCUIElement {
        let window = app.windows.firstMatch
        let all = window.outlines.allElementsBoundByIndex + window.tables.allElementsBoundByIndex
        return all.filter { $0.identifier != "sidebar" }
            .max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
            ?? window.outlines.firstMatch
    }

    /// Selects the row at a height of the part of the list that shows, or one above it where the
    /// list is shorter. Else a test of the selection would compare nothing with nothing.
    func selectRow(
        at height: CGFloat = 0.5, ifAny isOptional: Bool = false, file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let list = list
        let part = list.frame.intersection(app.windows.firstMatch.frame)
        let top = part.minY - list.frame.minY
        let selected = list.descendants(matching: .any)
            .matching(NSPredicate(format: "selected == true")).firstMatch
        for share in [1, 0.6, 0.36, 0.2] {
            list.coordinate(withNormalizedOffset: .zero)
                .withOffset(
                    CGVector(dx: min(180, part.width * 0.3), dy: top + part.height * height * share)
                ).click()
            if selected.waitForExistence(timeout: 1.5) { return }
        }
        if !isOptional { XCTFail("no row was there to select", file: file, line: line) }
    }

    func scrollList(_ distance: CGFloat = 230) {
        list.scroll(byDeltaX: 0, deltaY: -distance)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.8))
    }

    func wait(
        _ what: String, seconds: Double = 15, file: StaticString = #filePath, line: UInt = #line,
        until isTrue: () -> Bool
    ) {
        let end = Date(timeIntervalSinceNow: seconds)
        while !isTrue() {
            if Date() > end {
                let titles = app.windows.allElementsBoundByIndex.map(\.title)
                return XCTFail("not in time: \(what); windows: \(titles)", file: file, line: line)
            }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        }
    }

    func waitForWindows(_ count: Int, file: StaticString = #filePath, line: UInt = #line) {
        wait("\(count) windows", file: file, line: line) { app.windows.count == count }
    }

    func expect(front title: String, file: StaticString = #filePath, line: UInt = #line) {
        wait("\(title) is in front", file: file, line: line) {
            app.windows.count > 0 && isInFront(title)
        }
    }

    // MARK: On disk

    /// All that macOS has saved for the app's windows.
    func savedState() throws -> String { try MachineHelper.savedState.ask() }
}
