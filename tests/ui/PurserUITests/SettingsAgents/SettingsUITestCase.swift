import XCTest

/// The Settings window's General, Agents & API and Devices, found by what a person sees there.
class SettingsUITestCase: PurserUITestCase {
    var settings: XCUIElement { app.windows.matching(identifier: "settings").firstMatch }
    var sheet: XCUIElement { settings.sheets.firstMatch }

    /// Starts the app and opens Settings at a pane.
    func open(
        _ pane: String, _ segment: String? = nil, _ start: StartMode = .synthetic,
        scene: String? = nil
    ) {
        launch(start, page: "overview", scene: scene)
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 20))
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "no Settings window")
        settings.toolbars.buttons[pane].click()
        XCTAssertTrue(app.windows[pane].waitForExistence(timeout: 5), "no \(pane)")
        if let segment { choose(segment) }
    }

    /// As the synthetic household has it: it reads as a host it is not.
    static let longOrigin =
        "https://agent-gateway.example.com.sign-in-and-continue-to-your-household-ledger-events"
        + ".receiver.example.net"

    static func contains(_ words: String) -> NSPredicate {
        NSPredicate(format: "value CONTAINS %@", words)
    }

    func choose(_ segment: String) {
        let button = settings.radioButtons[segment]
        see(button, segment)
        button.click()
    }

    func see(
        _ element: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "no \(what)", file: file, line: line)
    }

    func gone(
        _ element: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertTrue(
            element.waitForNonExistence(timeout: 10), "\(what) is still there", file: file,
            line: line)
    }

    func wait(
        _ what: String, file: StaticString = #filePath, line: UInt = #line,
        until isTrue: () -> Bool
    ) {
        let end = Date(timeIntervalSinceNow: 10)
        while !isTrue(), Date() < end {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        }
        XCTAssertTrue(isTrue(), "not in time: \(what)", file: file, line: line)
    }

    func key(_ key: XCUIKeyboardKey, _ flags: XCUIElement.KeyModifierFlags = []) {
        app.typeKey(key, modifierFlags: flags)
    }

    /// A control by its identifier, whatever kind of element the system makes of it.
    func control(_ id: String) -> XCUIElement {
        settings.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    func table(_ name: String) -> XCUIElement { settings.tables[name] }

    func cell(_ text: String, in name: String) -> XCUIElement {
        table(name).staticTexts.matching(NSPredicate(format: "value == %@", text)).firstMatch
    }

    /// Any text of the window or its sheet that contains the words.
    func text(_ words: String) -> XCUIElement {
        settings.descendants(matching: .any).matching(
            .words(words)
        ).firstMatch
    }

    func value(_ element: XCUIElement) -> String { element.value as? String ?? "" }

    func hasKeyboard(_ element: XCUIElement) -> Bool {
        element.exists && element.value(forKey: "hasKeyboardFocus") as? Bool ?? false
    }

    /// Presses Tab until the control has the keyboard.
    func tab(to id: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = control(id)
        for _ in 0..<40 {
            if hasKeyboard(element) { return }
            key(.tab)
        }
        XCTFail("Tab does not reach \(id)", file: file, line: line)
    }

    /// Scrolls the pane until the control can be clicked.
    func reveal(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        see(element, "control", file: file, line: line)
        let pane = settings.scrollViews.firstMatch
        for _ in 0..<30 where !element.isHittable { pane.scroll(byDeltaX: 0, deltaY: -80) }
        XCTAssertTrue(element.isHittable, "out of reach: \(element)", file: file, line: line)
    }

    /// Replaces a field's text and leaves the rest to the test.
    func replace(_ element: XCUIElement, with text: String) {
        element.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText(text)
    }

    func confirm(_ button: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = sheet.buttons[button]
        see(button, "question", file: file, line: line)
        button.click()
        gone(button, "the question", file: file, line: line)
    }

    /// Keeps pictures of the window, with a sheet that may reach past it. The Settings window has
    /// one size, so the same picture stands for its smallest.
    func picture(_ name: String, sizes: [String], appearance: String) {
        var area = settings.frame
        if sheet.exists { area = area.union(sheet.frame) }
        guard
            let pixels = XCUIScreen.main.screenshot().image
                .cgImage(forProposedRect: nil, context: nil, hints: nil),
            let screen = NSScreen.screens.first
        else { return XCTFail("no picture of the screen") }
        let scale = CGFloat(pixels.width) / screen.frame.width
        guard
            let part = pixels.cropping(
                to: area.applying(CGAffineTransform(scaleX: scale, y: scale))),
            let data = NSBitmapImageRep(cgImage: part).representation(using: .png, properties: [:])
        else { return XCTFail("no picture of the window") }
        for size in sizes {
            let picture = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            picture.name = "\(name)--\(size)--\(appearance)"
            picture.lifetime = .keepAlways
            add(picture)
        }
    }
}
