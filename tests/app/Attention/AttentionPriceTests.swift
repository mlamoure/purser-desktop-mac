import AppKit
import SwiftUI
import Testing

@testable import PurserKit

/// A newer price for a holding, in a window that is never put on the screen.
@MainActor @Suite struct AttentionPriceTests {
    private func amountField(in view: NSView?) -> AmountField? {
        view as? AmountField ?? view?.subviews.lazy.compactMap { amountField(in: $0) }.first
    }

    @Test func aCoinsPriceCanBeTyped() throws {
        var item = AttentionItem("prices:a", type: "stale_prices", title: "Example Wallet")
        item.prices = [.init(symbol: "TEST", facts: "", status: nil)]
        let actions = AttentionActions(
            lastPriceDay: LedgerDay("2026-12-25"), today: LedgerDay("2026-12-26"))
        let window = NSWindow(
            contentViewController: NSHostingController(
                rootView: AttentionPrice(price: item.prices[0], item: item, actions: actions)
                    .environment(
                        \.values, Values(locale: Locale(identifier: "en_US"), timeZone: .gmt))))
        window.isReleasedWhenClosed = false
        window.layoutIfNeeded()
        let field = try #require(amountField(in: window.contentView))
        field.stringValue = "0.00001234"
        field.textDidChange(
            Notification(name: NSText.didChangeNotification, object: NSTextView()))
        #expect(field.problem == nil && field.value == Money("0.00001234"))
    }
}
