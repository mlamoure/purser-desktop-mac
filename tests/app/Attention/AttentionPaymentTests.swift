import AppKit
import SwiftUI
import Testing

@testable import PurserKit

/// Mark Paid, in a window that is never put on the screen.
@MainActor @Suite struct AttentionPaymentTests {
    @Observable final class Redraw { var count = 0 }

    private struct Redrawn: View {
        let redraw: Redraw
        let record: (Money, LedgerDay) async throws -> Void

        var body: some View {
            PaymentSheet(
                payment: .init(
                    title: "Mark Paid: Example Bill", action: "Mark Paid",
                    note: "Note \(redraw.count)", amountLabel: "Amount paid:",
                    amount: Money("95.00"), currency: "USD", date: LedgerDay("2026-12-20")),
                today: LedgerDay("2026-12-26")!, record: record)
        }
    }

    private func amountField(in view: NSView?) -> AmountField? {
        view as? AmountField ?? view?.subviews.lazy.compactMap { amountField(in: $0) }.first
    }

    private func type(_ text: String, in field: AmountField) {
        field.stringValue = text
        field.textDidChange(
            Notification(name: NSText.didChangeNotification, object: NSTextView()))
    }

    @Test func anEmptiedAmountIsNotTheScheduledOne() async throws {
        let redraw = Redraw()
        var recorded: [(Money, LedgerDay)] = []
        let window = NSWindow(
            contentViewController: NSHostingController(
                rootView: Redrawn(redraw: redraw) { recorded.append(($0, $1)) }
                    .environment(
                        \.values, Values(locale: Locale(identifier: "en_US"), timeZone: .gmt))))
        window.isReleasedWhenClosed = false
        window.layoutIfNeeded()
        func pressReturn() async throws {
            let event = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: "\r",
                    charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
            _ = window.performKeyEquivalent(with: event)
            try await Task.sleep(for: .milliseconds(100))
        }
        let field = try #require(amountField(in: window.contentView))
        #expect(field.stringValue == "95.00")

        type("", in: field)
        redraw.count += 1
        try await Task.sleep(for: .milliseconds(100))
        window.layoutIfNeeded()
        #expect(field.stringValue == "", "a redraw does not fill the field again")

        let height = window.contentView?.fittingSize.height ?? 0
        try await pressReturn()
        #expect(recorded.isEmpty)
        window.layoutIfNeeded()
        #expect((window.contentView?.fittingSize.height ?? 0) > height, "the field says why")

        type("90.00", in: field)
        try await pressReturn()
        #expect(await happens { !recorded.isEmpty })
        #expect(recorded.first?.0 == Money("90") && recorded.first?.1.iso == "2026-12-20")
    }
}
