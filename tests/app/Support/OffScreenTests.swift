import AppKit
import Testing

@MainActor @Suite(.serialized) struct OffScreenTests {
    private func window() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: -20000, y: -20000, width: 1, height: 1), styleMask: .borderless,
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        return window
    }

    /// This process's windows that are on a screen.
    private var shown: [[String: Any]] {
        let all = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID)
        return (all as? [[String: Any]] ?? []).filter {
            $0[kCGWindowOwnerPID as String] as? Int32 == getpid()
        }
    }

    @Test func nothingComesOntoAScreen() async throws {
        try #require(OffScreen.isInstalled)
        let (window, sheet) = (window(), window())
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        window.order(.above, relativeTo: 0)
        window.setIsVisible(true)
        NSWindowController(window: window).showWindow(nil)
        window.beginSheet(sheet) { _ in }
        NSApplication.shared.activate()
        #expect(window.attachedSheet === sheet && window.sheets == [sheet])
        #expect(sheet.sheetParent === window)
        window.endSheet(sheet)
        #expect(window.attachedSheet == nil)
        #expect(!window.isVisible && !window.isKeyWindow && !NSApplication.shared.isActive)
        // The window server follows a moment later.
        try await Task.sleep(for: .milliseconds(200))
        #expect(shown.isEmpty)
    }

    /// Fails `scripts/check` when it is run with `TEST_RUNNER_PURSER_SHOW_WINDOW=1`, which shows that
    /// its watch sees a window. Nobody else does: it is one clear point, far from every screen.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PURSER_SHOW_WINDOW"] == "1"))
    func aWindowOrderedInIsSeen() async throws {
        let window = window()
        OffScreen.reallyShow(window)
        try await Task.sleep(for: .seconds(1))
        window.orderOut(nil)
    }
}
