/// An account's balance: its history, what is scheduled ahead, and on a brokerage account what was
/// put in.
struct BalanceModel: ChartModel {
    let read: BalanceRead
    let values: Values
    let steps: [ChartStep]
    let firstStep: Int

    static let putInLabel = "Starting value plus money added"
    /// The most a day's card lists before "+3 more".
    static let eventsOnCard = 5

    init(_ read: BalanceRead, values: Values) {
        self.read = read
        self.values = values
        let scheduled = Set(read.markers.filter { $0.kind == .scheduled }.compactMap(\.index))
        let extreme = Self.extreme(read)
        // Today's balance and the forecast's first day are one step: the later.
        let shown = read.points.indices.filter { index in
            let next = index + 1
            return next == read.points.endIndex || read.points[next].date != read.points[index].date
        }
        steps = shown.map { index in
            let point = read.points[index]
            let events = point.forecast ? point.events ?? [] : []
            // By its place, not its day: what today opened with is not what this step reads.
            let isExtreme = extreme?.index == index
            return ChartStep(
                place: .day(point.date), value: point.value,
                card: Self.card(point, isExtreme: isExtreme, read: read, values: values),
                isScheduled: read.forecast != nil && scheduled.contains(index),
                pins: read.forecast != nil && (!events.isEmpty || isExtreme),
                opens: .day(point.date))
        }
        firstStep =
            steps.firstIndex { $0.place == .day(read.today) } ?? max(steps.count - 1, 0)
    }

    var currency: String { read.currency }
    var title: String { read.owed ? "Amount owed" : "Balance" }
    var titleDetail: String? { read.method == "postings+holdings" ? "Cash and holdings" : nil }
    var ranges: [String] { Values.offeredRanges(read.ranges) }
    var range: String? { read.history }

    var emptyReason: String? {
        read.firstActivity == nil || read.points.count < 2 ? "No balance history yet." : nil
    }

    private var lowLabel: String { read.owed ? "Most owed" : "Lowest" }
    private var threshold: Money? {
        read.creditLimit ?? read.marker(.minimumBalance)?.value
    }

    private static func extreme(_ read: BalanceRead) -> BalanceRead.Marker? {
        (read.marker(.lowest) ?? read.marker(.mostOwed)).flatMap { marker in
            marker.index.map(read.points.indices.contains) == true ? marker : nil
        }
    }

    private func money(_ money: Money?, _ sign: Values.SignStyle = .automatic) -> String {
        values.money(money, currency: currency, sign: sign)
    }

    // MARK: Words

    /// "Dec 18, 2026 · $180.84 below your $2,000 minimum"
    private func lowDetail(_ lowest: BalanceRead.Lowest) -> String {
        let day = values.day(lowest.date)
        let limit = values.threshold(threshold, currency: currency)
        if let below = lowest.belowMinimum {
            let short = values.nonzeroMoney(below, currency: currency)
            return "\(day) · \(short) below your \(limit) minimum"
        }
        if let over = lowest.overLimit {
            return
                "\(day) · \(values.nonzeroMoney(over, currency: currency)) over your \(limit) limit"
        }
        return lowest.forecast ? "\(day) · forecast" : day
    }

    var summary: String {
        guard emptyReason == nil, let first = read.points.first, let last = read.points.last else {
            return emptyReason ?? title
        }
        let window = read.history.map { " " + values.chartRangeInWords($0).lowercased() } ?? ""
        var text = "\(title)\(window): \(money(first.value)) on \(values.day(first.date))"
        if read.forecast != nil, let current = read.tiles.current {
            text += ", \(money(current)) today."
        } else {
            text += " to \(money(last.value)) on \(values.day(last.date))."
        }
        if let lowest = read.tiles.lowest {
            text += " \(lowLabel) \(money(lowest.value)) on \(lowDetail(lowest))."
        }
        if let end = read.tiles.atEnd, let days = read.forecast {
            text += " In \(days) days, \(money(end.value)) on \(values.day(end.date))."
        }
        return ([text] + notes.map(\.text)).joined(separator: " ")
    }

    var tiles: [ChartTile] {
        guard emptyReason == nil else { return [] }
        var tiles: [ChartTile] = []
        let owed = read.owed ? " owed" : ""
        if let change = read.tiles.change {
            let window = read.history.map { ", " + values.chartRangeInWords($0).lowercased() } ?? ""
            let percent = read.tiles.changePercent.map { values.signedPercent($0) + " · " } ?? ""
            tiles.append(
                ChartTile(
                    label: "Change\(window)", value: money(change, .always) + owed,
                    tone: read.owed ? change.negated.gainTone : change.gainTone,
                    detail: "\(percent)the forecast is not counted"))
        }
        if let lowest = read.tiles.lowest {
            let isPast = lowest.belowMinimum != nil || lowest.overLimit != nil
            tiles.append(
                ChartTile(
                    label: lowLabel, value: money(lowest.value),
                    tone: isPast ? .negative : .plain, detail: lowDetail(lowest),
                    detailTone: isPast ? .negative : .secondary))
        }
        if let end = read.tiles.atEnd, let days = read.forecast {
            tiles.append(
                ChartTile(
                    label: "In \(days) days", value: money(end.value) + owed,
                    detail: "\(values.day(end.date)) · forecast"))
        }
        return tiles
    }

    var notes: [ChartNote] {
        guard emptyReason == nil, let foot = read.footnote else { return [] }
        let alerts = read.alerts.compactMap {
            values.alert($0, limit: read.creditLimit, currency: currency)
        }
        let dip = foot.couldDip.map {
            ChartNote(
                "Could dip to \(money($0.value)) on \(values.day($0.date)).", tone: .warning,
                hint: "If estimated amounts come in at the edge of their range.")
        }
        return alerts.map { ChartNote($0, tone: .warning) } + (dip.map { [$0] } ?? [])
    }

    private var drawsPutIn: Bool { read.points.count { $0.putIn != nil } > 1 }

    var legend: [LegendKey] {
        guard emptyReason == nil, drawsPutIn || read.footnote != nil else { return [] }
        var keys =
            drawsPutIn
            ? [
                LegendKey("Value", swatch: .line),
                LegendKey(
                    Self.putInLabel, swatch: .dashed, tone: .secondary,
                    hint: "The value with the market taken out: the gap above it is your gain."),
            ]
            : [
                LegendKey(
                    title, swatch: .line,
                    hint: read.owed
                        ? "What is owed at the end of each day."
                        : "The balance at the end of each day.")
            ]
        guard let foot = read.footnote else { return keys }
        let noun = read.owed ? "amount owed" : "balance"
        let count = foot.scheduledCount
        keys.append(
            foot.flat
                ? LegendKey(
                    "No scheduled transactions", swatch: .dashed,
                    hint: "Nothing is scheduled on this account, so the forecast stays flat.")
                : LegendKey(
                    "Forecast · \(count) scheduled", swatch: .dashed,
                    hint: "What your "
                        + values.count(count, "scheduled transaction", "scheduled transactions")
                        + " \(count == 1 ? "does" : "do") to the \(noun)."))
        if foot.banded {
            keys.append(
                LegendKey(
                    "Estimate range", swatch: .band,
                    hint: "Bills with estimated amounts could land anywhere in the band."))
        }
        return keys
    }

    // MARK: Drawing

    var series: [ChartSeries] {
        guard emptyReason == nil else { return [] }
        let point = { (point: BalanceRead.Point) in ChartPoint(.day(point.date), point.value) }
        var history = read.points.filter { !$0.forecast }.map(point)
        var ahead = read.points.filter(\.forecast).map(point)
        // The dashed line starts where the solid one ends.
        if let last = history.last, !ahead.isEmpty { ahead.insert(last, at: 0) }
        if history.count < 2 { history = [] }
        var series: [ChartSeries] = []
        if drawsPutIn {
            series.append(
                ChartSeries(
                    id: "put-in", name: Self.putInLabel,
                    points: read.points.compactMap { point in
                        point.putIn.map { ChartPoint(.day(point.date), $0) }
                    }, style: .dotted, tone: .secondary))
        }
        if !history.isEmpty {
            series.append(
                ChartSeries(
                    id: "history", name: drawsPutIn ? "Value" : title, points: history,
                    style: .line(filled: true)))
        }
        if !ahead.isEmpty {
            series.append(
                ChartSeries(id: "forecast", name: "Forecast", points: ahead, style: .forecast))
        }
        return series
    }

    var bands: [ChartBand] {
        let ahead = read.points.filter(\.forecast)
        var bands: [ChartBand] = []
        if ahead.contains(where: { $0.low != nil && $0.high != nil }) {
            bands.append(
                ChartBand(
                    ahead.map { point in
                        .init(
                            .day(point.date), low: point.low ?? point.value,
                            high: point.high ?? point.value)
                    }))
        }
        // Days ahead below the minimum. A limit is not shaded, as on the web.
        if read.creditLimit == nil, let minimum = threshold,
            ahead.contains(where: { $0.value < minimum })
        {
            bands.append(
                ChartBand(
                    ahead.map {
                        .init(.day($0.date), low: min($0.value, minimum), high: minimum)
                    }, tone: .negative))
        }
        return bands
    }

    var references: [ChartReference] {
        guard let threshold else { return [] }
        let name = read.creditLimit == nil ? "Minimum" : "Limit"
        return [
            ChartReference(
                threshold, label: "\(name) \(values.threshold(threshold, currency: currency))")
        ]
    }

    var marks: [ChartMark] {
        guard emptyReason == nil else { return [] }
        var marks: [ChartMark] = []
        if let index = Self.extreme(read)?.index {
            let point = read.points[index]
            let isPast =
                read.tiles.lowest?.belowMinimum != nil || read.tiles.lowest?.overLimit != nil
            marks.append(
                ChartMark(
                    .extreme, at: .day(point.date), value: point.value,
                    label: "\(lowLabel) \(money(point.value)) · "
                        + values.day(point.date, .monthAndDay),
                    tone: isPast ? .negative : .accent))
        }
        guard read.forecast != nil else { return marks }
        // Where the history ends: today's balance, before what is due today.
        if let index = read.marker(.today)?.index, read.points.indices.contains(index) {
            let point = read.points[index]
            marks.append(
                ChartMark(.today, at: .day(point.date), value: point.value, label: "Today"))
        }
        return marks
            + steps.filter(\.isScheduled).map {
                ChartMark(.scheduled, at: $0.place, value: $0.value)
            }
    }

    /// The gain, only where no forecast follows the history.
    var bracket: ChartBracket? {
        guard drawsPutIn, read.forecast == nil, let gain = read.tiles.gain,
            let last = read.points.last(where: { $0.putIn != nil }), let putIn = last.putIn
        else { return nil }
        let amount = values.money(gain, currency: currency, sign: .always, places: 0)
        return ChartBracket(
            from: putIn, to: last.value, label: "\(amount) gain", tone: gain.gainTone)
    }

    // MARK: A day

    private static func card(
        _ point: BalanceRead.Point, isExtreme: Bool, read: BalanceRead, values: Values
    ) -> ChartCard {
        let currency = read.currency
        func row(_ label: String, _ amount: Money, _ sign: Values.SignStyle = .automatic)
            -> ChartCard.Row
        {
            ChartCard.Row(
                label, values.money(amount, currency: currency, sign: sign),
                tone: sign == .always ? amount.amountTone : amount.isNegative ? .negative : .plain,
                spoken: values.spokenMoney(amount, currency: currency, sign: sign))
        }
        let title = values.day(point.date)
        let low = read.owed ? "Most owed on the chart" : "Lowest on the chart"
        var notes = isExtreme ? [low] : []
        if !point.forecast, let putIn = point.putIn, let gain = point.gain {
            return ChartCard(
                title: title,
                rows: [
                    row("Value", point.value), row(putInLabel, putIn), row("Gain", gain, .always),
                ], notes: notes)
        }
        let events = point.forecast ? point.events ?? [] : []
        let after = read.owed ? "Owed after" : "Balance after"
        let plain = read.owed ? "Amount owed" : "Balance"
        var rows = [row(events.isEmpty ? plain : after, point.value)]
        if let low = point.low, let high = point.high, low != point.value || high != point.value {
            let ends = [low, high].map { values.money($0, currency: currency) }
            let spoken = [low, high].map { values.spokenMoney($0, currency: currency) }
            rows.append(
                ChartCard.Row(
                    "Could be", ends.joined(separator: " to "), tone: .secondary,
                    spoken: spoken.joined(separator: " to ")))
        }
        let listed = events.prefix(eventsOnCard).map { event in
            let basis =
                event.isEstimate ? event.basis.map { values.choice(.amountBasis, $0) } : nil
            let detail = [event.detail, basis, event.overdue ? "overdue" : nil].compactMap { $0 }
            return ChartCard.Row(
                event.name, values.eventAmount(event, currency: currency),
                detail: detail.isEmpty ? nil : detail.joined(separator: " · "),
                tone: event.amount.amountTone,
                spoken: values.spokenMoney(
                    event.amount, currency: currency, sign: .always, estimated: event.isEstimate))
        }
        if events.count > eventsOnCard { notes.append("+\(events.count - eventsOnCard) more") }
        return ChartCard(
            title: title, badge: point.forecast ? "Forecast" : nil, rows: rows,
            events: Array(listed), notes: notes)
    }
}
