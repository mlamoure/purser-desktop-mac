import XCTest

extension PurserUITestCase {
    /// Keeps a picture of the app's front window as `screen`.
    ///
    /// Under `scripts/capture` it takes every variant (light and dark, at the size the window has
    /// and at its minimum) and leaves the window as it was; with `--audit` only at the size it has,
    /// and each is audited. In an ordinary run it takes and audits the window as it is.
    ///
    /// `open` brings up what closes when the window changes, a popover, and is called at each size.
    func capture(_ screen: String, open: () -> Void = {}) {
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 10), "no window to capture")
        guard suite.capturing else {
            open()
            attach(window, as: screen)
            return checkAccessibility(screen)
        }
        let size = window.frame.size
        // Every light picture comes first: on macOS 27 the change back from dark to light often
        // does not happen.
        for (appearance, style) in [("light", XCUIDevice.Appearance.light), ("dark", .dark)] {
            setAppearance(style, of: window)
            // On macOS 26 the toolbar follows later than the page (`ContentController`).
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 2))
            let sizes = [("default", size.width, size.height), ("minimum", 0, 0)]
            for (name, width, height) in sizes.prefix(suite.auditing ? 1 : 2) {
                resize(window, to: CGSize(width: width, height: height))
                // Buttons that come back from the toolbar's » menu fade in.
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
                if name == "minimum" {
                    let now = window.frame.size
                    XCTAssertTrue(
                        now.width < size.width || now.height < size.height,
                        "the window did not get smaller, so there is no picture at its minimum size"
                    )
                }
                open()
                attach(window, as: "\(screen)--\(name)--\(appearance)")
            }
            auditCapture(screen, appearance)
        }
        XCUIDevice.shared.appearance = .light
        resize(window, to: size)
    }

    /// Makes the system light or dark, and waits until `window` looks it: the system cross-fades
    /// between the two, and now and then it starts late. A picture is never taken in the wrong one.
    func setAppearance(
        _ style: XCUIDevice.Appearance, of window: XCUIElement, file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCUIDevice.shared.appearance = style
        let end = Date(timeIntervalSinceNow: 20)
        var asked = Date()
        var last = -1.0
        repeat {
            let now = brightness(of: window)
            // The window is mostly background. Twice the same means that the fade is over.
            if (now > 0.5) == (style == .light), abs(now - last) < 0.002 { return }
            last = now
            if Date().timeIntervalSince(asked) > 5 {
                // The change got lost.
                XCUIDevice.shared.appearance = style == .light ? .dark : .light
                XCUIDevice.shared.appearance = style
                asked = Date()
            }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
        } while Date() < end
        XCTFail("the window did not change its appearance", file: file, line: line)
    }

    /// How bright a window is on the whole, from 0 to 1.
    func brightness(of window: XCUIElement) -> Double {
        let image = window.screenshot().image
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side)
        guard let picture = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
            let context = CGContext(
                data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return -1 }
        context.interpolationQuality = .medium
        context.draw(picture, in: CGRect(x: 0, y: 0, width: side, height: side))
        return pixels.reduce(0) { $0 + Double($1) } / Double(pixels.count) / 255
    }

    /// Drags the window's corner until it has `size`, or the nearest size the window allows.
    func resize(_ window: XCUIElement, to size: CGSize) {
        let frame = window.frame
        guard frame.size != size else { return }
        let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1))
            .withOffset(CGVector(dx: -2, dy: -2))
        let change = CGVector(dx: size.width - frame.width, dy: size.height - frame.height)
        // A click, not a press: on macOS 27 a press that moves does not drag a window.
        corner.click(forDuration: 0.5, thenDragTo: corner.withOffset(change))
    }

    func attach(_ window: XCUIElement, as name: String) {
        let picture = withPopover(window) ?? XCTAttachment(screenshot: window.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    /// The window and all of its open popover, which reaches past the window's edge.
    private func withPopover(_ window: XCUIElement) -> XCTAttachment? {
        let popover = window.popovers.firstMatch
        guard popover.exists else { return nil }
        let picture = XCUIScreen.main.screenshot().image
        guard let pixels = picture.cgImage(forProposedRect: nil, context: nil, hints: nil),
            let screen = NSScreen.screens.first
        else { return nil }
        // The picture gives its size in pixels, and elements theirs in points.
        let scale = CGFloat(pixels.width) / screen.frame.width
        let area = window.frame.union(popover.frame)
            .applying(CGAffineTransform(scaleX: scale, y: scale))
        guard let part = pixels.cropping(to: area),
            let data = NSBitmapImageRep(cgImage: part).representation(using: .png, properties: [:])
        else { return nil }
        return XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
    }
}
