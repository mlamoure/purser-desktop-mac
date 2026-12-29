import XCTest

/// Keys, clicks and scrolls with as few questions to the app as XCTest allows. Before each event it
/// asks the app it is for about its windows, and with 50,000 rows that takes seconds and keeps the
/// app's main thread busy. So keys are sent many at a time, and scrolls and drags by way of the Dock, which has
/// nothing to describe. Those take the keyboard from the app: a click in its window gives it back.
@MainActor final class Hand {
    private let app: XCUIApplication
    private let window: XCUICoordinate
    private let windowOrigin: CGPoint
    private let dock = XCUIApplication(bundleIdentifier: "com.apple.dock")
        .coordinate(withNormalizedOffset: .zero)
    private lazy var dockOrigin = dock.screenPoint

    init(_ app: XCUIApplication, _ window: XCUIElement) {
        self.app = app
        self.window = window.coordinate(withNormalizedOffset: .zero)
        windowOrigin = self.window.screenPoint
    }

    func press(_ keys: XCUIKeyboardKey..., times: Int = 1) {
        app.typeText(String(repeating: keys.map(\.rawValue).joined(), count: times))
    }

    func press(_ key: String, _ flags: XCUIElement.KeyModifierFlags) {
        app.typeKey(key, modifierFlags: flags)
    }

    func type(_ text: String) { app.typeText(text) }

    func click(_ point: CGPoint) { inWindow(point).click() }

    /// A click that asks the app nothing. The next key does.
    func clickOnScreen(_ point: CGPoint) { onScreen(point).click() }

    func scroll(_ point: CGPoint, by distance: CGFloat, times: Int) {
        let place = onScreen(point)
        for _ in 0..<times { place.scroll(byDeltaX: 0, deltaY: -distance) }
    }

    /// `speed` is in points a second.
    func drag(from start: CGPoint, to end: CGPoint, speed: CGFloat) {
        onScreen(start).click(
            forDuration: 0.1, thenDragTo: onScreen(end), withVelocity: XCUIGestureVelocity(speed),
            thenHoldForDuration: 0.1)
    }

    private func onScreen(_ point: CGPoint) -> XCUICoordinate {
        dock.withOffset(CGVector(dx: point.x - dockOrigin.x, dy: point.y - dockOrigin.y))
    }

    private func inWindow(_ point: CGPoint) -> XCUICoordinate {
        window.withOffset(CGVector(dx: point.x - windowOrigin.x, dy: point.y - windowOrigin.y))
    }
}
