import Foundation
import Observation
import PurserAPI

/// One lot in full: how it opened, and what has been sold from it.
@MainActor @Observable public final class LotModel: Identifiable {
    /// A line of what happened to the lot.
    public struct Event: Identifiable, Hashable, Sendable {
        public let id: String
        public let title: String
        public let lines: [String]
        /// The sale's row in the register.
        public let transaction: String?
        /// A closed lot of a capture, which can be voided.
        public let canVoid: Bool
    }

    public struct Fact: Hashable, Sendable {
        public let label: String
        public let value: String
        /// As VoiceOver says it, where the characters say nothing.
        public var spoken: String?
    }

    public let id: String
    private typealias Read = Components.Schemas.LotDetailOut

    private let part = SpendingPart<Bool, Read>()
    private let captures = SpendingPart<Bool, [Components.Schemas.CaptureRecordOut]>()
    @ObservationIgnored private let page: HoldingPageModel

    init(_ id: String, of page: HoldingPageModel, reads: Reads) {
        self.id = id
        self.page = page
        part.read(.get("/lots/\(id)"), about: true, from: reads)
        captures.read(
            .get(
                "/accounts/\(page.account)/captures", query: [("kind", "lots"), ("limit", "200")]),
            about: true, from: reads)
    }

    private var values: Values { page.session.values }
    private var figures: HoldingCells {
        HoldingCells(currency: page.currency, benchmark: nil, values: values)
    }
    private func money(_ text: String?) -> String { figures.money(text).text }
    /// Of one share or one coin.
    private func price(_ text: String?) -> String {
        figures.price(text, isCrypto: page.isCrypto).text
    }

    public var problem: String? {
        part.problem.map { "Could not load the lot: \(ErrorWords($0).sentence)" }
    }
    public var hasRead: Bool { part.answer != nil }

    /// `Lot acquired Jul 9, 2024`
    public var title: String {
        part.answer.map { "Lot acquired \(values.day(LedgerDay($0.value.acquiredOn)))" }
            ?? "Lot details"
    }

    /// `Plan purchase · Payroll · Short, long Dec 10, 2027`
    public var subtitle: String? {
        guard let lot = part.answer?.value else { return nil }
        let term = [
            values.choice(.lotTerm, lot.term.value1?.rawValue),
            LedgerDay(lot.longOn ?? "").map { "long \(values.day($0))" },
        ].compactMap(\.self).joined(separator: ", ")
        return [LotTables.source(plan: lot.plan, acquisition: lot.acquisition, values), term]
            .compactMap(\.self).joined(separator: " · ")
    }

    /// The name as it is edited.
    public var plan: String { part.answer?.value.plan ?? "" }
    public var namedBy: String? {
        guard let lot = part.answer?.value, lot.status.value1 != .voided else { return nil }
        return values.named(
            by: lot.planSource?.value1?.rawValue, on: LedgerDay(lot.planNamedOn ?? ""))
    }
    public var canRename: Bool {
        part.answer.map { $0.value.status.value1 != .voided } == true
            && page.session.person?.canWrite == true
    }

    public var tiles: [ChartTile] {
        guard let lot = part.answer?.value else { return [] }
        let gain = figures.gain(lot.unrealizedGain, percent: lot.gainPct)
        return [
            ChartTile(
                label: "Shares left", value: values.quantity(lot.remaining),
                detail: lot.openedQuantity.map { "of \(values.quantity($0)) acquired" }),
            ChartTile(
                label: "Cost basis left", value: money(lot.remainingBasis),
                detail: lot.currentBasisPerShare.map { "\(price($0)) a share" }),
            ChartTile(label: "Value", value: money(lot.marketValue)),
            ChartTile(
                label: "Unrealized gain", value: gain.text, tone: gain.tone, detail: gain.detail,
                detailTone: gain.tone),
        ]
    }

    /// How it opened.
    public var facts: [Fact] {
        guard let lot = part.answer?.value else { return [] }
        func shares(_ text: String?, _ unit: String = "shares") -> String {
            text == nil ? Values.missing : "\(values.quantity(text)) \(unit)"
        }
        var facts: [Fact] = []
        if let opening = lot.opening, opening.kind == "buy" {
            facts += [
                Fact(label: "Shares", value: values.quantity(opening.quantity)),
                Fact(label: "Price", value: price(opening.price)),
                Fact(label: "Fees", value: money(opening.fees)),
            ]
        }
        if let vest = lot.vest {
            facts += [
                Fact(label: "Vested", value: shares(vest.gross, "units")),
                Fact(label: "Withheld for tax", value: shares(vest.withheld)),
                Fact(label: "Delivered into this lot", value: shares(vest.delivered)),
                Fact(label: "Price at vest (fair market value)", value: price(vest.price)),
            ]
        }
        if lot.opening == nil, lot.vest == nil {
            facts.append(
                Fact(
                    label: "Shares in the broker's capture", value: values.quantity(lot.quantity)))
        }
        facts.append(Fact(label: "Cost basis", value: money(lot.costBasis)))
        if lot.externalRefWithheld {
            facts.append(
                Fact(label: "Broker's lot reference", value: "••••", spoken: "Withheld"))
        } else if let reference = lot.externalRef {
            facts.append(Fact(label: "Broker's lot reference", value: reference))
        }
        return facts
    }

    /// What happened to it, oldest first.
    public var history: [Event] {
        guard let lot = part.answer?.value else { return [] }
        let opened = LedgerDay(lot.opening?.occurredOn ?? lot.vest?.date ?? lot.acquiredOn)
        let how =
            lot.opening?.kind == "buy"
            ? "Opened by the buy" : lot.vest != nil ? "Opened by the vest" : "Opened"
        let price = lot.opening?.price ?? lot.vest?.price
        let start = Event(
            id: "opened", title: "\(values.day(opened)) · \(how)",
            lines: lot.openedQuantity.map {
                [
                    "+\(values.quantity($0)) shares"
                        + (price == nil ? "" : " at \(self.price(price))")
                        + " · basis \(money(lot.costBasis))"
                ]
            } ?? [], transaction: nil, canVoid: false)
        return [start] + lot.dispositionRows.filter(\.live).map(event)
    }

    private func event(_ row: Disposition) -> Event {
        let isCaptured = row.origin?.value1 == .capture
        let isSale = isCaptured ? row.proceeds != nil : row.eventKind == "sell"
        let title =
            "\(values.day(LedgerDay(row.disposedOn))) · \(isSale ? "Sold" : "Transferred out") "
            + "\(values.quantity(row.quantity)) shares"
        let from: String
        if isCaptured {
            let day = captures.answer?.value.first { $0.id == row.captureId }
                .flatMap { LedgerDay($0.asOf) }
            from =
                day.map { "Closed lot from the capture of \(values.day($0))" }
                ?? "Closed lot from a capture"
        } else {
            from =
                values.choice(.lotSelection, row.method)
                + (row.price == nil ? "" : " · \(price(row.price)) a share")
        }
        var result =
            (isCaptured && row.proceeds == nil ? "No sale" : "Proceeds \(money(row.proceeds))")
            + " · basis \(money(row.costBasis)) · gain \(figures.gain(row.realizedGain).text)"
        switch row.term?.value1 {
        case .long: result += ", long-term"
        case .short: result += ", short-term"
        default: break
        }
        if let wash = row.washSaleAdjustment { result += " · wash sale \(money(wash))" }
        return Event(
            id: row.id, title: title, lines: [from, result],
            transaction: isCaptured ? nil : row.transactionId,
            canVoid: isCaptured && !page.isAccountClosed
                && page.session.person?.canWrite == true)
    }

    public static let source =
        "Lots come from your broker's lot list and from the buys, vests and sales recorded for "
        + "this account."

    public func rename(to name: String) async throws { try await page.rename(lot: id, to: name) }
    public func void(_ event: Event) async throws { try await page.voidClosedLot(event.id, of: id) }
}
