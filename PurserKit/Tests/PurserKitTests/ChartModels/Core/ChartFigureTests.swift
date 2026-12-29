import Foundation
import Testing

@testable import PurserKit

/// The app works out no figure of a chart.
@Suite struct ChartFigureTests {
    private let values = Sample.values

    /// Each way the read's own numbers may be written.
    private func allowed(_ json: Any, into found: inout Set<String>) {
        switch json {
        case let text as String:
            guard let money = Money(text) else { return }
            for sign in [Values.SignStyle.automatic, .always, .never] {
                for places in [nil, 0] {
                    found.insert(values.money(money, currency: "USD", sign: sign, places: places))
                }
                found.insert(values.nonzeroMoney(money, currency: "USD", sign: sign))
            }
            found.insert(values.threshold(money, currency: "USD"))
            found.insert(values.signedPercent(money))
        case let number as NSNumber: found.insert("\(number)%")
        case let list as [Any]: for item in list { allowed(item, into: &found) }
        case let object as [String: Any]: for item in object.values { allowed(item, into: &found) }
        default: break
        }
    }

    private func figures(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\u{2212}", with: "-")
            .matches(of: /[-+]?\$[0-9][0-9,]*(\.[0-9]+)?|[-+]?[0-9]+(\.[0-9]+)?%/)
            .map { String($0.output.0) }
    }

    private func texts(_ model: any ChartModel) -> [String] {
        var texts = [model.summary] + model.notes.flatMap { [$0.text, $0.hint ?? ""] }
        texts += model.legend.flatMap { [$0.label, $0.hint ?? ""] }
        texts += model.tiles.flatMap { [$0.label, $0.value, $0.detail ?? ""] }
        texts += model.references.map(\.label) + model.marks.compactMap(\.label)
        texts += [model.bracket?.label ?? ""]
        for card in model.steps.map(\.card) {
            texts += (card.rows + card.events).flatMap { [$0.label, $0.value, $0.detail ?? ""] }
            texts += card.notes
        }
        if case .rows(let groups) = model.layout {
            texts += groups.flatMap(\.rows).flatMap { [$0.label, $0.value, $0.hint] }
        }
        return texts
    }

    @Test func everyFigureShownCameFromTheRead() throws {
        for (name, data, model) in try Sample.all() {
            var read: Set<String> = []
            allowed(try JSONSerialization.jsonObject(with: data), into: &read)
            let shown = texts(model).flatMap(figures)
            #expect(shown.count > 3, "\(name): too few figures")
            for figure in Set(shown) {
                #expect(read.contains(figure), "\(name): \(figure) is not in the read")
            }
        }
    }

    @Test func everyPositionIsAnAmountOfTheRead() throws {
        for (name, data, model) in try Sample.all() {
            var amounts: Set<Decimal> = []
            func collect(_ json: Any) {
                switch json {
                case let text as String: Money(text).map { _ = amounts.insert($0.decimal) }
                case let list as [Any]: list.forEach(collect)
                case let object as [String: Any]: object.values.forEach(collect)
                default: break
                }
            }
            collect(try JSONSerialization.jsonObject(with: data))
            var drawn = model.series.flatMap(\.points).map(\.value) + model.steps.map(\.value)
            drawn += model.references.map(\.value) + model.marks.map(\.value)
            drawn += model.bands.flatMap(\.slices).flatMap { [$0.low, $0.high] }
            drawn += model.bracket.map { [$0.from, $0.to] } ?? []
            #expect(!drawn.isEmpty)
            #expect(drawn.allSatisfy { amounts.contains($0.decimal) }, "\(name)")
        }
    }

    @Test func theCheckCatchesAMadeUpAmount() throws {
        var read: Set<String> = []
        allowed(try JSONSerialization.jsonObject(with: try Sample.json("balance")), into: &read)
        #expect(!read.contains("$1,000,000.01"))
        #expect(
            figures("lowest $1,819.16 on Dec 18, 2026, -4.93% and 55%, \u{2212}$5.")
                == ["$1,819.16", "-4.93%", "55%", "-$5"])
    }
}
