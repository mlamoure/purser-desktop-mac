import Foundation

/// The bank row the server would match to a planned one, as `GET /matching/proposed` lists it.
public struct RecommendedMatch: Decodable, Hashable, Sendable {
    struct Line: Decodable, Hashable, Sendable {
        let target: String
        let amount: Money
        let difference: Money?
        let scheduledAmount: Money?

        enum CodingKeys: String, CodingKey {
            case target, amount, difference
            case scheduledAmount = "scheduled_amount"
        }
    }

    let id: String
    let expectedID: String
    let postedID: String
    let scheduleName: String?
    let expectedPayee: String?
    let expectedDescription: String?
    let expectedDate: LedgerDay?
    let expectedRowAmount: Money?
    let variance: Money?
    let recordedCategory: String?
    let recordedLines: [Line]?
    let asksFirst: Bool?
    let bankText: BankTextOffer?

    enum CodingKeys: String, CodingKey {
        case id, variance
        case expectedID = "expected_id"
        case postedID = "posted_id"
        case scheduleName = "schedule_name"
        case expectedPayee = "expected_payee"
        case expectedDescription = "expected_description"
        case expectedDate = "expected_date"
        case expectedRowAmount = "expected_row_amount"
        case recordedCategory = "recorded_category"
        case recordedLines = "recorded_lines"
        case asksFirst = "asks_first"
        case bankText = "bank_text"
    }
}

/// Whether a schedule could know the bank's text from now on.
struct BankTextOffer: Decodable, Hashable, Sendable {
    let accepted: Bool
    let offer: String?
    let scheduleID: String

    enum CodingKeys: String, CodingKey {
        case accepted, offer
        case scheduleID = "schedule_id"
    }
}

/// What Purser proposes for a row, for the person to say yes or no to.
public enum Recommendation: Hashable, Sendable {
    case match(RecommendedMatch)
    case transfer(TransferPair)
    case split(RecommendedSplit)

    /// The chip in the Category cell.
    public var label: String {
        switch self {
        case .match: "Recommended match"
        case .transfer: "Recommended transfer"
        case .split: "Recommended split"
        }
    }

    /// The button that says yes, and the one that says no.
    public var accept: String {
        switch self {
        case .match: "Match"
        case .transfer: "Link Transfer…"
        case .split: "Split Like This"
        }
    }

    public var reject: String {
        switch self {
        case .match: "Not This One"
        case .transfer: "Not a Transfer"
        case .split: "Reject This One"
        }
    }

    public static let notATransferHelp = "These two transactions are never linked automatically"
    public static let neverHelp =
        "Never for this payee suppresses future suggestions on this account."
}

/// What the popover of a chip shows of a recommendation.
public struct RecommendationCard: Hashable, Sendable {
    public struct Figure: Hashable, Sendable {
        public let label: String
        public let value: String
        public let spoken: String
    }

    public let title: String
    public let subtitle: String?
    public let figures: [Figure]
    public let lines: SplitCard?
    /// Over the lines: `Recorded as`.
    public let linesTitle: String?
    /// The schedule asks before it records these lines.
    public let asksFirst: Bool
    public let left: Money?
    public let totalLabel: String?

    public static let asksFirstWords = "asks you first"

    public init(
        _ recommendation: Recommendation, of row: RegisterTransaction, in context: RegisterContext
    ) {
        let values = context.values
        func figure(_ label: String, _ amount: Money) -> Figure {
            Figure(
                label: label,
                value: values.money(amount, currency: context.currency, sign: .always),
                spoken: values.spokenMoney(amount, currency: context.currency, sign: .always))
        }
        title = recommendation.label
        switch recommendation {
        case .split(let split):
            subtitle = split.source(in: context)
            figures = []
            lines = SplitCard(
                split.lines.map { .init(target: $0.target, amount: $0.amount) },
                account: row.accountPath ?? context.accountPath, names: context.names)
            linesTitle = nil
            asksFirst = false
            left = nil
            totalLabel = lines?.totalLabel
        case .transfer(let pair):
            let side = pair.otherSide(from: row.id)
            subtitle = side.subject
            figures = [
                side.date.map {
                    Figure(label: "Its date", value: context.day($0), spoken: values.day($0, .long))
                },
                side.text?.nonblank.map { Figure(label: "Bank text", value: $0, spoken: $0) },
                figure("Its amount", side.amount),
            ].compactMap(\.self)
            (lines, linesTitle, asksFirst, left, totalLabel) = (nil, nil, false, nil, nil)
        case .match(let match):
            let amount = row.amount ?? .zero
            let bankSide = amount.isNegative ? "This payment" : "This deposit"
            subtitle = match.subject(in: context)
            var figures = [
                match.expectedRowAmount.map {
                    figure(match.scheduleName == nil ? "Expected" : "Scheduled", $0)
                }, figure(bankSide, amount),
                match.variance.flatMap { $0.isZero ? nil : figure("Difference", $0) },
            ].compactMap(\.self)
            let recorded = match.recordedLines ?? []
            lines = SplitCard(
                recorded.map { line in
                    .init(
                        target: line.target, amount: line.amount,
                        change: line.difference.flatMap {
                            $0.isZero
                                ? nil : .init(difference: $0, scheduled: line.scheduledAmount)
                        })
                }, account: context.accountPath, names: context.names, showsShares: false)
            if lines == nil, let category = match.recordedCategory {
                let name = context.names.category(category, moneyIn: row.isMoneyIn)
                figures.append(Figure(label: "Category", value: name, spoken: name))
            }
            self.figures = figures
            linesTitle = lines == nil ? nil : "Recorded as"
            asksFirst = lines != nil && match.asksFirst == true
            let rest = Money.sum([amount] + recorded.map(\.amount.negated))
            left = recorded.isEmpty || rest?.isZero == true ? nil : rest
            totalLabel = lines == nil ? nil : "Total · \(bankSide.lowercased())"
        }
    }

    /// The whole of it as VoiceOver reads the chip.
    public func spoken(in context: RegisterContext) -> String {
        var parts = [title]
        if let subtitle { parts.append(subtitle) }
        if !figures.isEmpty {
            parts.append(figures.map { "\($0.label) \($0.spoken)" }.joined(separator: ", "))
        }
        func money(_ amount: Money?) -> String {
            context.values.spokenMoney(amount, currency: context.currency, sign: .always)
        }
        if let lines {
            var named = lines.groups.flatMap(\.lines).map { line in
                let text = "\(line.name) \(money(line.amount))"
                guard let change = line.change else { return text }
                guard let scheduled = change.scheduled else { return "\(text), added line" }
                return "\(text), difference \(money(change.difference)), "
                    + "scheduled \(money(scheduled))"
            }
            if let left { named.append("Left to place \(money(left))") }
            let start = linesTitle ?? "Lines"
            parts.append(
                "\(start)\(asksFirst ? ", \(Self.asksFirstWords)" : ""): "
                    + named.joined(separator: "; "))
            parts.append("Total \(money(lines.total))")
        }
        return parts.joined(separator: ". ")
    }
}

extension RecommendedSplit {
    /// `Copied from your Nov 19 split of Contoso ($120.00)`
    fileprivate func source(in context: RegisterContext) -> String? {
        if let schedule { return "Copied from the schedule \(schedule)" }
        guard let copiedFromDate else { return nil }
        let amount = copiedFromAmount.map {
            " (\(context.values.money($0, currency: context.currency)))"
        }
        let of = payee.map { " of \($0)" } ?? ""
        return "Copied from your \(context.day(copiedFromDate)) split\(of)\(amount ?? "")"
    }
}

extension RecommendedMatch {
    /// `Contoso Payroll · scheduled Dec 21`
    fileprivate func subject(in context: RegisterContext) -> String {
        let name =
            scheduleName ?? expectedPayee?.nonblank ?? expectedDescription?.nonblank
            ?? "An expected row"
        guard let expectedDate else { return name }
        return "\(name) · \(scheduleName == nil ? "" : "scheduled ")\(context.day(expectedDate))"
    }
}

extension TransferPair {
    /// The other row of the pair, seen from one of them.
    struct Side: Hashable, Sendable {
        let subject: String
        let account: String?
        let date: LedgerDay?
        let text: String?
        let amount: Money
    }

    func otherSide(from id: String) -> Side {
        let isOutgoing = outgoingID == id
        let account = isOutgoing ? incomingAccount : outgoingAccount
        return Side(
            subject:
                "A transfer \(isOutgoing ? "to" : "from") \(account ?? "another account")",
            account: account, date: isOutgoing ? incomingDate : outgoingDate,
            text: isOutgoing ? incomingText : outgoingText,
            amount: isOutgoing ? amount : amount.negated)
    }

    func otherID(from id: String) -> String { outgoingID == id ? incomingID : outgoingID }
}
