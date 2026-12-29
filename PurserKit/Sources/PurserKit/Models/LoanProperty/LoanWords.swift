import Foundation

// A loan in the web's words: `LoanSummary.tsx` and `LoanPayoffCard.tsx`.

extension Values {
    /// `6.375%`: every place the server sent that says something.
    public func annualRate(_ rate: String) -> String {
        percent(rate, places: Money(rate)?.decimalPlaces ?? 0)
    }

    /// `Aug 2045`. A payoff is projected to a month, not to a day.
    public func payoffMonth(_ day: LedgerDay?) -> String {
        day.map { month($0, short: true) } ?? Self.missing
    }

    /// `6 years 1 month`, or `6 yr 1 mo` in a table.
    func span(months: Int, short: Bool = false) -> String {
        let size = abs(months)
        let parts = [
            (size / 12, short ? ("yr", "yr") : ("year", "years")),
            (size % 12, short ? ("mo", "mo") : ("month", "months")),
        ]
        return parts.filter { $0.0 > 0 }.map { count($0.0, $0.1.0, $0.1.1) }
            .joined(separator: " ")
    }
}

extension LoanPayoff {
    private func money(_ money: Money?, _ values: Values) -> String {
        values.money(money, currency: currency)
    }

    /// The line above the chart: its rate, its payment, what is due next, how long it runs, and
    /// what is special about it.
    public func facts(_ values: Values) -> [String] {
        let kind = values.choice(.rateType, rateType).lowercased()
        var facts = ["\(values.annualRate(rate)) \(kind)"]
        if let payment = hasSchedule ? scheduledPayment : requiredPayment {
            let cadence =
                hasSchedule ? scheduledCadence : values.choice(.paymentFrequency, frequency)
            facts.append(
                [
                    money(payment, values), hasSchedule ? "scheduled" : "required",
                    cadence?.lowercased(),
                ].compactMap(\.self).joined(separator: " "))
        }
        if let nextDue {
            let amount = nextDueAmount.map { ": \(money($0, values)) required" } ?? ""
            facts.append("Next due \(values.day(nextDue))\(amount)")
        }
        facts.append("Started \(values.payoffMonth(started)) · \(values.span(months: term))")
        if isAdjustable, let nextRateChange {
            facts.append("Next change \(values.day(nextRateChange))")
        }
        if let interestOnlyUntil {
            facts.append("Interest only until \(values.day(interestOnlyUntil))")
        }
        return facts
    }

    /// The four figures, each with what it rests on.
    public func figures(_ values: Values) -> [ChartTile] {
        let basis = hasSchedule ? "On your schedule" : "On required payments"
        let saved = interestSaved.map {
            " · about \(values.money($0, currency: currency, places: 0)) less over the life of "
                + "the loan"
        }
        let original = originalPayoff.map { " · original date \(values.payoffMonth($0))" }
        let caps =
            isAdjustable
            ? "\nIf the rate rises to its caps · \(values.payoffMonth(cappedPayoff))" : ""
        return [
            ChartTile(label: "Interest paid to date", value: money(interestPaid, values)),
            ChartTile(
                label: "Interest paid in \(String(year)) so far",
                value: money(interestPaidThisYear, values)),
            ChartTile(
                label: "Interest still to pay", value: money(interestToPay, values),
                detail: basis + (saved ?? "")),
            ChartTile(
                label: "Projected payoff", value: values.payoffMonth(payoff),
                detail: basis + (original ?? "") + caps),
        ]
    }

    /// Under the chart's heading.
    public func basis(_ values: Values) -> String {
        let words =
            "From the balance on \(values.day(asOf)) (\(money(owed, values))). Past months open "
            + "in the register."
        return assumesNoDraws ? words + " Projected payoff assumes no new draws." : words
    }

    // MARK: Comparing

    /// One way to pay, beside the others.
    public struct Row: Hashable, Sendable, Identifiable {
        /// The line of the chart it is.
        public let id: String
        public let label: String
        public let paid: String
        public let payoff: String
        public let interest: String
        /// Against the required payments: `6 yr sooner · $41,012.33 less`.
        public let against: String
        public let balloon: String?
        public let warning: String?
    }

    public func rows(_ values: Values) -> [Row] {
        let usual = comparison.filter {
            $0.kind != "what_if" && ($0.kind != "scheduled" || hasSchedule)
        }
        return (usual + comparison.filter { $0.kind == "what_if" }).map { row in
            let isWhatIf = row.kind == "what_if"
            let curve =
                isWhatIf
                ? curves.whatIf : row.kind == "scheduled" ? curves.scheduled : curves.required
            let once = isWhatIf ? whatIf?.onceAmount.map { "\(money($0, values)) once" } : nil
            let paid = [row.paid.map { money($0, values) }, once].compactMap(\.self)
            let against = [
                row.monthsSooner.map { difference($0, short: true, values) },
                row.interestLess.map { difference($0, values) },
            ].compactMap(\.self)
            return Row(
                id: row.kind, label: values.choice(.loanCurve, row.kind),
                paid: paid.isEmpty ? Values.missing : paid.joined(separator: " + "),
                payoff: values.payoffMonth(row.payoff), interest: money(row.interestToPay, values),
                against: against.isEmpty ? Values.missing : against.joined(separator: " · "),
                balloon: curve?.balloon.map {
                    "Balloon of \(money($0.amount, values)) due \(values.day($0.date))"
                },
                warning: row.grows
                    ? "This payment does not cover the interest; the balance grows." : nil)
        }
    }

    /// The heading over what is paid each time.
    public var paidHeading: String {
        let isMonthly =
            frequency == "monthly" && (!hasSchedule || scheduledCadence?.lowercased() == "monthly")
        return isMonthly ? "Paid per month" : "Paid per period"
    }

    private func difference(_ months: Int, short: Bool, _ values: Values) -> String {
        guard months != 0 else { return "same payoff month" }
        return "\(values.span(months: months, short: short)) \(months > 0 ? "sooner" : "later")"
    }

    private func difference(_ interest: Money, _ values: Values) -> String {
        guard !interest.isZero else { return "same interest" }
        let size = values.money(interest, currency: currency, sign: .never)
        return "\(size) \(interest.isNegative ? "more" : "less")"
    }

    /// What the what-if comes to, in a sentence. Nil without one.
    public func scenarioSummary(_ values: Values) -> String? {
        guard let whatIf else { return nil }
        let interest = whatIf.interestLess.map { difference($0, values) }
        let isSame = whatIf.interestLess?.isZero == true
        guard let months = whatIf.monthsSooner else {
            if isSame { return "The what-if has the same interest as your schedule." }
            if let interest { return "The what-if has \(interest) interest than your schedule." }
            func result(_ day: LedgerDay?) -> String {
                day == nil
                    ? "has no projected payoff" : "projects payoff in \(values.payoffMonth(day))"
            }
            return "The what-if \(result(curves.whatIf?.payoff)). Your schedule \(result(payoff))."
        }
        let when =
            months == 0
            ? "The what-if has the same payoff month as your schedule"
            : "The what-if is \(difference(months, short: false, values)) than your schedule"
        guard let interest else { return "\(when)." }
        return "\(when) and \(isSame ? "the same interest" : "\(interest) interest")."
    }
}
