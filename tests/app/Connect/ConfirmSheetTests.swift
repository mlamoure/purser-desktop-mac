import AppKit
import PurserKit
import Testing

/// The question whether to trust a server. Its window is never put on the screen.
@MainActor @Suite struct ConfirmSheetTests {
    private static let pin = String(repeating: "0123456789abcdef", count: 4)
    private static let groups = Array(repeating: "0123 4567 89ab cdef", count: 4)
        .joined(separator: " ")

    private final class Answers { var given: [Bool] = [] }
    private let answers = Answers()

    private func ask(
        _ address: String = "purser.example.com:8443", pinned: Bool = true,
        replaced: String? = nil
    ) throws -> (sheet: ConfirmSheet, window: NSWindow) {
        let trust = pinned ? "fp=sha256:\(Self.pin)" : "trust=system"
        let link = try ConnectLink(parsing: "purser://connect?url=https://\(address)&\(trust)")
        let sheet = ConfirmSheet(link: link, version: "2027.1.0", replaced: replaced) {
            [answers] in answers.given.append($0)
        }
        let window = sheet.makeWindow()
        window.layoutIfNeeded()
        return (sheet, window)
    }

    private func press(_ characters: String, in window: NSWindow) throws {
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: 0))
        if !window.performKeyEquivalent(with: event) { window.firstResponder?.keyDown(with: event) }
    }

    private func texts(_ view: NSView) -> [NSTextField] {
        view.subviews.flatMap { ($0 as? NSTextField).map { [$0] } ?? texts($0) }
            .filter { !$0.isHidden }
    }

    @Test func itShowsTheAddressAndTheFingerprintAsTheyAre() throws {
        let (sheet, _) = try ask()
        let shown = texts(sheet.view)
        #expect(
            shown.contains { $0.stringValue == "Is this your Purser at purser.example.com:8443?" })
        #expect(shown.contains { $0.stringValue == "purser.example.com:8443" && $0.isSelectable })
        #expect(shown.contains { $0.stringValue == "Purser 2027.1.0" })
        let fingerprint = try #require(shown.first { $0 is FingerprintField })
        #expect(fingerprint.stringValue == Self.groups && fingerprint.isSelectable)
        #expect(fingerprint.accessibilityValue()?.hasPrefix("0 1 2 3, 4 5 6 7, 8 9 a b") == true)
        // Eight groups to a line, so two lines.
        let line = fingerprint.font.map { NSLayoutManager().defaultLineHeight(for: $0) } ?? 0
        #expect(fingerprint.frame.height > 1.5 * line && fingerprint.frame.height < 2.5 * line)
    }

    @Test func returnTrustsNothingUntilThePersonIsOnAButton() throws {
        let (sheet, window) = try ask()
        #expect(window.defaultButtonCell == nil)
        window.makeFirstResponder(window.initialFirstResponder)
        try press("\r", in: window)
        #expect(answers.given.isEmpty)
        // Tab, whatever the Mac's Keyboard Navigation setting: Cancel first, then Trust.
        window.selectNextKeyView(nil)
        #expect(window.firstResponder === sheet.cancel)
        window.selectNextKeyView(nil)
        #expect(window.firstResponder === sheet.trust)
        #expect(answers.given.isEmpty)
        try press("\r", in: window)
        #expect(answers.given == [true])
    }

    @Test func escapeCancelsAndOneAnswerCounts() throws {
        let (sheet, window) = try ask()
        window.makeFirstResponder(sheet.trust)
        try press("\u{1B}", in: window)
        sheet.trust.performClick(nil)
        #expect(answers.given == [false])
    }

    @Test func aLongAddressIsShownToItsEnd() throws {
        // As long as a name can be.
        let name =
            (1...5).map { "\($0)" + String(repeating: "a", count: 47) }
            .joined(separator: ".") + ".example"
        let (sheet, window) = try ask(name)
        let long = texts(sheet.view).filter { $0.stringValue.contains(name) }
        #expect(long.count == 2)
        for field in long {
            let needed = field.cell?.cellSize(
                forBounds: NSRect(x: 0, y: 0, width: field.frame.width, height: 10_000))
            #expect(field.frame.height >= (needed?.height ?? .infinity) - 1)
            #expect(field.frame.maxX <= window.frame.width)
        }
    }

    @Test func aServerTheMacTrustsHasNoFingerprintToCompare() throws {
        let (sheet, _) = try ask(pinned: false, replaced: "home.example.com")
        let shown = texts(sheet.view).map(\.stringValue)
        #expect(shown.contains("Issued by an authority this Mac trusts"))
        #expect(!texts(sheet.view).contains { $0 is FingerprintField })
        #expect(shown.contains { $0.hasPrefix("This Mac is connected to home.example.com.") })
    }

    @Test func aProblemThatComesLaterIsShown() throws {
        let (sheet, _) = try ask()
        sheet.show(problem: "Another connection link was opened.")
        #expect(
            texts(sheet.view).contains { $0.stringValue == "Another connection link was opened." })
    }
}
