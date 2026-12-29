import AppKit
import SwiftUI
import Testing

@testable import PurserKit

/// Beside a field for shares or a price stands the number as it was read: `1,875` for `1.875` is a
/// thousand and more, which nothing else on the form says.
@MainActor @Suite(.serialized) struct ReadingTests {
    private static let taxable = "285376b8-fb4e-53ed-8bb5-9dab6baf6652"
    private let german = Values(locale: Locale(identifier: "de_DE"), timeZone: .gmt)

    private func window(_ view: some View) -> NSWindow {
        Spoken.start()
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.isReleasedWhenClosed = false
        window.layoutIfNeeded()
        return window
    }

    /// What VoiceOver says of the numbers that were read, in the order they stand.
    private func readings(in window: NSWindow) -> [String] {
        window.layoutIfNeeded()
        return Spoken.texts(in: window.contentView).filter { $0.hasPrefix("Read as") }
    }

    private func find<V: NSView>(_ type: V.Type, in view: NSView?) -> V? {
        view as? V ?? view?.subviews.lazy.compactMap { find(type, in: $0) }.first
    }

    private func type(_ text: String, in field: NSTextField) {
        field.stringValue = text
        field.textDidChange(
            Notification(name: NSText.didChangeNotification, object: NSTextView()))
    }

    @Test func sharesAndAPriceOfAPurchase() async throws {
        let home = try await InvestmentsHarness()
        let page = home.open(
            HoldingPage.self, .holding(account: InvestmentsHarness.ira, symbol: "EXIN"))
        await home.wait("the holding") { page.model.editable != nil }
        let form = try #require(
            PositionForm(
                .buy, account: InvestmentsHarness.ira, position: page.model.editable,
                session: home.session))
        let window = window(
            PositionSheet(form: form) {}.environment(\.values, home.session.values))
        #expect(readings(in: window) == [])
        form.quantity = "1,875"
        form.price = "2.5"
        await home.wait("both") {
            readings(in: window) == ["Read as 1875", "Read as 2.50"]
        }
        // What is no number is not read as one.
        form.quantity = "1,87"
        await home.wait("the price alone") { readings(in: window) == ["Read as 2.50"] }
    }

    @Test func sharesOfASaleAndOfItsLots() async throws {
        let home = try await InvestmentsHarness(scene: .investmentsTax)
        let model = try #require(
            SellEstimateModel(
                scope: .all, account: Self.taxable, symbol: "EXTM", session: home.session))
        model.start()
        defer { model.stop() }
        await home.wait("the estimate") { !model.tiles.isEmpty }
        let window = window(
            SellSheet(model: model) { _ in }.environment(\.values, home.session.values)
                .environment(\.tableDefaults, home.session.preferences))
        await home.wait("the shares it starts with") {
            readings(in: window) == ["Read as 40"]
        }
        model.way = .choose
        await home.wait("the lots") { !model.lots.isEmpty }
        model.shares = "1,875"
        model.take("1,250", from: try #require(model.lots.first?.id))
        await home.wait("both") {
            readings(in: window) == ["Read as 1875", "Read as 1250"]
        }
    }

    @Test func thePriceOfAnOldHolding() async throws {
        var item = AttentionItem("prices:a", type: "stale_prices", title: "Example Wallet")
        item.prices = [.init(symbol: "TEST", facts: "", status: nil)]
        let actions = AttentionActions(
            lastPriceDay: LedgerDay("2026-12-25"), today: LedgerDay("2026-12-26"))
        let window = window(
            AttentionPrice(price: item.prices[0], item: item, actions: actions)
                .environment(\.values, german))
        type("1.875", in: try #require(find(AmountField.self, in: window.contentView)))
        for _ in 0..<200 where readings(in: window).isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(readings(in: window) == ["Read as 1875,00"])
    }

    @Test func thePurchasePriceOfAnAsset() async throws {
        let window = window(
            NewAccountSheet(today: try #require(LedgerDay("2026-12-26"))) { _ in }
                .environment(\.values, german))
        let kinds = try #require(find(NSSegmentedControl.self, in: window.contentView))
        kinds.selectedSegment = 1
        kinds.sendAction(kinds.action, to: kinds.target)
        for _ in 0..<200 where find(AmountField.self, in: window.contentView) == nil {
            try await Task.sleep(for: .milliseconds(10))
            window.layoutIfNeeded()
        }
        type("450.000", in: try #require(find(AmountField.self, in: window.contentView)))
        for _ in 0..<200 where readings(in: window).isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(readings(in: window) == ["Read as 450000,00"])
    }
}
