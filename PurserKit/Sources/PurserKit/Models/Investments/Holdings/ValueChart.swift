import PurserAPI

/// The value of investments over a period, against what was put in.
struct ValueChart: ChartModel {
    let steps: [ChartStep]
    let currency: String
    let summary: String
    let tiles: [ChartTile]
    private let putIn: [ChartPoint]
    private let gain: Money?
    private let gainWords: String

    static let putInWords = "Starting value plus money added"
    static let putInMeaning =
        "The value with the market taken out: the gap above it is your gain."

    init(
        _ read: PerfRead, period: InvestmentPeriod, asOf: Bool, currency: String = "USD",
        values: Values
    ) {
        self.currency = currency
        func money(_ text: String?, _ sign: Values.SignStyle = .automatic) -> String {
            values.money(Money(text), currency: currency, sign: sign)
        }
        func spoken(_ text: String?, _ sign: Values.SignStyle = .automatic) -> String {
            values.spokenMoney(Money(text), currency: currency, sign: sign)
        }
        let days = (read.series ?? []).compactMap { point in
            LedgerDay(point.date).map { ($0, point) }
        }
        steps = days.compactMap { day, point in
            Money(point.value).map { value in
                ChartStep(
                    place: .day(day), value: value,
                    card: ChartCard(
                        title: values.day(day),
                        rows: [
                            .init("Value", money(point.value), spoken: spoken(point.value)),
                            .init(
                                Self.putInWords, money(point.putIn), tone: .secondary,
                                spoken: spoken(point.putIn)),
                            .init(
                                "Gain", money(point.gain, .always),
                                tone: Money(point.gain)?.tone ?? .plain,
                                spoken: spoken(point.gain, .always)),
                        ]))
            }
        }
        putIn = days.compactMap { day, point in
            Money(point.putIn).map { ChartPoint(.day(day), $0) }
        }
        gain = Money(read.figures?.gain)
        gainWords =
            gain.map {
                values.money($0, currency: currency, sign: .always, places: 0) + " gain"
            } ?? ""

        var detail: String?
        if let figures = read.figures {
            let rate =
                figures.yourReturn.value == nil ? "" : " (\(values.rate(figures.yourReturn)))"
            let verb = gain?.isNegative == true ? "lost" : "gained"
            detail =
                "\(money(figures.gain, .always))\(rate) \(verb) "
                + values.phrase(period, of: read.period, asOf: asOf) + ", "
                + values.added(figures.moneyAdded, currency: currency)
        }
        tiles = [
            ChartTile(
                label: "Total value", value: money(read.figures?.endValue), detail: detail,
                detailTone: gain?.tone ?? .plain)
        ]
        let what = "Value over the period against the starting value plus money added."
        summary = [what, tiles[0].value, detail].compactMap(\.self).joined(separator: " ")
    }

    var title: String { "Value" }

    var emptyReason: String? { steps.count > 1 ? nil : "No value in this period." }

    var legend: [LegendKey] {
        [
            LegendKey("Value", swatch: .line),
            LegendKey(
                Self.putInWords, swatch: .dashed, tone: .secondary, hint: Self.putInMeaning),
        ]
    }

    var series: [ChartSeries] {
        guard emptyReason == nil else { return [] }
        return [
            ChartSeries(
                id: "put in", name: Self.putInWords, points: putIn, style: .dotted,
                tone: .secondary),
            ChartSeries(
                id: "value", name: "Value", points: steps.map { ChartPoint($0.place, $0.value) },
                style: .line(filled: true)),
        ]
    }

    var bracket: ChartBracket? {
        guard let gain, let value = steps.last?.value, let start = putIn.last?.value, !gain.isZero
        else { return nil }
        return ChartBracket(from: value, to: start, label: gainWords, tone: gain.tone)
    }
}

extension Money {
    /// Green for a gain, red for a loss, and neither for nothing.
    var tone: ChartTone { isZero ? .plain : gainTone }
}
