import XCTest

/// A person without a pointer: every step is a key, and after each one the element that has the
/// keyboard is written down as VoiceOver, which follows it, would name it.
class KeyboardUITestCase: PurserUITestCase {
    /// The keys of a test and what was read after each.
    private(set) var script: [String] = []

    override func setUp() async throws {
        try await super.setUp()
        // Keyboard Navigation, as in System Settings › Keyboard: Tab goes to every control.
        launchArguments = ["-AppleKeyboardUIMode", "2"]
        script = []
    }

    override func tearDown() async throws {
        if !script.isEmpty { keep(script.joined(separator: "\n"), as: "spoken--\(name)") }
        try await super.tearDown()
    }

    // MARK: What has the keyboard

    /// Cells are left out: those of the sidebar all say that they have the keyboard, whatever has it.
    /// The list says it for its rows. A group says it for a control inside it, which is the one meant.
    var focused: XCUIElement {
        let all = app.descendants(matching: .any)
        let element = all.matching(
            NSPredicate(
                format: "hasKeyboardFocus == true AND NOT elementType IN %@",
                [XCUIElement.ElementType.cell, .group, .window, .sheet].map(\.rawValue))
        ).firstMatch
        if element.exists { return element }
        return all.matching(
            NSPredicate(
                format: "hasKeyboardFocus == true AND elementType != %d",
                XCUIElement.ElementType.cell.rawValue)
        ).firstMatch
    }

    func hasKeyboard(_ element: XCUIElement) -> Bool {
        element.exists && element.value(forKey: "hasKeyboardFocus") as? Bool ?? false
    }

    /// What VoiceOver says for the element with the keyboard; in a list, for the selected row.
    func reading() -> (words: String, frame: CGRect)? {
        guard focused.exists, let shot = try? focused.snapshot() else { return nil }
        let own = Spoken(shot).text
        guard [.table, .outline].contains(shot.elementType) else { return (own, shot.frame) }
        let row = shot.children.first {
            [.tableRow, .outlineRow].contains($0.elementType) && $0.isSelected
        }
        guard let row else { return (own, shot.frame) }
        return ("\(own) > \(Self.sentence(of: row))", shot.frame)
    }

    /// A row's first cell has the whole sentence.
    private static func sentence(of row: any XCUIElementSnapshot) -> String {
        func first(_ element: any XCUIElementSnapshot) -> String? {
            if element.elementType == .cell, !element.label.isEmpty { return element.label }
            for child in element.children { if let words = first(child) { return words } }
            return nil
        }
        return first(row) ?? Spoken(row).text
    }

    // MARK: Keys

    func press(
        _ key: XCUIKeyboardKey, _ flags: XCUIElement.KeyModifierFlags = [], times: Int = 1
    ) {
        for _ in 0..<times { app.typeKey(key, modifierFlags: flags) }
        note("\(Self.name(key.rawValue, flags))\(times > 1 ? " ×\(times)" : "")")
    }

    func press(_ key: String, _ flags: XCUIElement.KeyModifierFlags) {
        app.typeKey(key, modifierFlags: flags)
        note(Self.name(key.uppercased(), flags))
    }

    func type(_ text: String) {
        app.typeText(text)
        note("“\(text)”")
    }

    func note(_ step: String) {
        script.append("\(step)\n    \(reading()?.words ?? "(nothing has the keyboard)")")
    }

    /// Chooses a command as the keyboard does: ⌃F2 goes to the menu bar, typing to a menu and an
    /// item in it, Return into it.
    func chooseByKeys(_ path: String...) {
        app.typeKey(.F2, modifierFlags: [.control, .function])
        for (index, title) in path.enumerated() {
            app.typeText(title)
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.3))
            app.typeKey(index == 0 ? .downArrow : .return, modifierFlags: [])
        }
        note("menu bar: \(path.joined(separator: " › "))")
    }

    /// Tab, until the element has the keyboard.
    func tab(
        to element: XCUIElement, _ flags: XCUIElement.KeyModifierFlags = [], limit: Int = 40,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        for _ in 0..<limit {
            if hasKeyboard(element) { return }
            press(.tab, flags)
        }
        XCTFail("Tab does not reach \(element)", file: file, line: line)
    }

    private static func name(_ key: String, _ flags: XCUIElement.KeyModifierFlags) -> String {
        let signs: [(XCUIElement.KeyModifierFlags, String)] = [
            (.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘"),
        ]
        let names: [String: String] = [
            XCUIKeyboardKey.tab.rawValue: "Tab", XCUIKeyboardKey.return.rawValue: "Return",
            XCUIKeyboardKey.escape.rawValue: "Escape", XCUIKeyboardKey.space.rawValue: "Space",
            XCUIKeyboardKey.upArrow.rawValue: "↑", XCUIKeyboardKey.downArrow.rawValue: "↓",
            XCUIKeyboardKey.leftArrow.rawValue: "←", XCUIKeyboardKey.rightArrow.rawValue: "→",
            XCUIKeyboardKey.home.rawValue: "Home", XCUIKeyboardKey.end.rawValue: "End",
            XCUIKeyboardKey.pageDown.rawValue: "Page Down",
        ]
        return signs.filter { flags.contains($0.0) }.map(\.1).joined() + (names[key] ?? key)
    }

    // MARK: Waiting

    func see(
        _ element: XCUIElement, _ what: String, seconds: Double = 15,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertTrue(
            element.waitForExistence(timeout: seconds), "no \(what)", file: file, line: line)
    }

    func gone(
        _ element: XCUIElement, _ what: String, file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(
            element.waitForNonExistence(timeout: 10), "\(what) is still there", file: file,
            line: line)
    }

    func wait(
        _ what: String, seconds: Double = 10, file: StaticString = #filePath,
        line: UInt = #line, until isTrue: () -> Bool
    ) {
        let end = Date(timeIntervalSinceNow: seconds)
        while !isTrue(), Date() < end {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        }
        XCTAssertTrue(isTrue(), what, file: file, line: line)
    }
}
