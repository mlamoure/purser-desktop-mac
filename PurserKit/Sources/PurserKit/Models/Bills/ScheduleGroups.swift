import Foundation
import PurserAPI

/// Which schedules the page shows.
public enum ScheduleStatus: String, CaseIterable, Sendable {
    case active, paused, ended, all

    public var label: String {
        switch self {
        case .active: "Active"
        case .paused: "Paused"
        case .ended: "Ended"
        case .all: "All"
        }
    }

    public var request: APIRequest {
        .get("/schedules", query: self == .all ? [] : [("status", rawValue)])
    }

    /// What the page says when there are none.
    public var emptyWords: String {
        "No \(self == .all ? "" : rawValue + " ")scheduled transactions yet — create one, or run "
            + "detection and accept what Purser finds."
    }
}

/// A schedule as one account sees it. A transfer is in the list of both its accounts.
public struct ScheduleRow: Hashable, Sendable, Identifiable {
    public let account: Components.Schemas.AccountOut
    public var schedule: Schedule
    /// This is the transfer's other side, so the amount has the other sign.
    public let isOtherSide: Bool
    /// A transfer's other account. Nil when the server no longer lists it.
    public let other: Components.Schemas.AccountOut?

    public init(
        account: Components.Schemas.AccountOut, schedule: Schedule, isOtherSide: Bool,
        other: Components.Schemas.AccountOut?
    ) {
        self.account = account
        self.schedule = schedule
        self.isOtherSide = isOtherSide
        self.other = other
    }

    /// One for each account it is under.
    public var id: String { "\(account.id):\(schedule.id)" }

    public var amount: Money? { isOtherSide ? schedule.amount?.negated : schedule.amount }

    /// It pays a credit card, so an occurrence can take the card's statement balance.
    public var paysCard: Bool {
        guard schedule.isTransfer else { return false }
        return (isOtherSide ? account : other)?._type == "credit_card"
    }
}

/// One account's schedules, the next due first.
public struct ScheduleGroup: Hashable, Sendable, Identifiable {
    public let account: Components.Schemas.AccountOut
    public let rows: [ScheduleRow]

    public var id: String { account.id }

    func filter(_ isShown: (ScheduleRow) -> Bool) -> ScheduleGroup {
        ScheduleGroup(account: account, rows: rows.filter(isShown))
    }

    public var nextDue: LedgerDay? { rows.compactMap(\.schedule.nextDue).min() }

    /// The groups by account name. A schedule on an account that is not listed, or on a virtual
    /// one, has no group.
    public static func list(
        _ schedules: [Schedule], accounts: [Components.Schemas.AccountOut]
    ) -> [ScheduleGroup] {
        let byID = Dictionary(accounts.map { ($0.id, $0) }) { first, _ in first }
        var rows: [String: [ScheduleRow]] = [:]
        for schedule in schedules {
            let own = byID[schedule.accountID]
            let other = schedule.otherAccountID.flatMap { byID[$0] }
            if let own, !own.isVirtual {
                rows[own.id, default: []].append(
                    ScheduleRow(
                        account: own, schedule: schedule, isOtherSide: false, other: other))
            }
            if let other, !other.isVirtual, other.id != own?.id {
                rows[other.id, default: []].append(
                    ScheduleRow(account: other, schedule: schedule, isOtherSide: true, other: own))
            }
        }
        return accounts.compactMap { account in
            rows[account.id].map { ScheduleGroup(account: account, rows: $0.sorted(by: isBefore)) }
        }.sorted {
            $0.account.name.localizedStandardCompare($1.account.name) == .orderedAscending
        }
    }

    private static func isBefore(_ one: ScheduleRow, _ other: ScheduleRow) -> Bool {
        switch (one.schedule.nextDue, other.schedule.nextDue) {
        case (let a?, let b?) where a != b: return a < b
        case (_?, nil): return true
        case (nil, _?): return false
        default:
            // Two of one day keep their places when anything else about them changes.
            let names = [one, other].map { $0.schedule.payee ?? $0.schedule.categoryPath ?? "" }
            let order = names[0].localizedStandardCompare(names[1])
            return order == .orderedSame
                ? one.schedule.id < other.schedule.id : order == .orderedAscending
        }
    }
}

/// What a schedule's row says, as shown and as heard.
public struct ScheduleWords: Hashable, Sendable {
    /// A transfer by its other account; anything else by its payee, else its category, else its
    /// account. Never the memo.
    public let name: String
    public let category: String
    public let repeats: String
    public let amount: String
    public let spokenAmount: String
    /// Where an estimated amount comes from.
    public let amountSource: String?
    public let nextDue: String
    public let status: String

    public init(_ row: ScheduleRow, names: PathNames, values: Values) {
        let schedule = row.schedule
        if schedule.isTransfer {
            name =
                "Transfer \(row.isOtherSide ? "from" : "to") "
                + (row.other?.name ?? "another account")
            category = "Transfer"
        } else {
            let own = schedule.categoryPath.map(names.name)
            name = schedule.payee.flatMap { $0.isEmpty ? nil : $0 } ?? own ?? row.account.name
            category = own ?? Values.missing
        }
        repeats = values.cadence(schedule.rule, start: schedule.start)
        nextDue = values.day(schedule.nextDue)
        status = values.choice(.scheduleStatus, schedule.status)

        let isEstimated = schedule.amountType == "estimated"
        amountSource =
            !isEstimated
            ? nil
            : schedule.estimateBasis.map {
                "Estimated from the \(values.choice(.amountBasis, $0))"
            } ?? "Estimated from history"
        if isEstimated, schedule.estimateBasis == "counterparty_balance" {
            amount = "pays balance"
            spokenAmount = amount
        } else if isEstimated, row.amount == nil {
            amount = "from history"
            spokenAmount = "estimated from history"
        } else {
            amount =
                isEstimated
                ? values.estimate(row.amount, currency: schedule.currency)
                : values.money(row.amount, currency: schedule.currency)
            spokenAmount = values.spokenMoney(
                row.amount, currency: schedule.currency, estimated: isEstimated)
        }
    }

    public var isEstimated: Bool { amountSource != nil }

    /// The sentence VoiceOver reads.
    public var spoken: String {
        [name, spokenAmount, category, repeats, "next due \(nextDue)", status]
            .joined(separator: ", ")
    }
}

extension Values {
    /// Beside an account's name: "3 scheduled · next due Dec 18, 2026".
    public func summary(_ group: ScheduleGroup) -> String {
        let count = scheduled(group.rows.count)
        return group.nextDue.map { "\(count) · next due \(day($0))" } ?? count
    }

    func scheduled(_ count: Int) -> String {
        "\(count.formatted(IntegerFormatStyle(locale: locale))) scheduled"
    }

    /// Nil when no suggestion waits.
    public func suggestions(_ count: Int) -> String? {
        if count < 1 { return nil }
        return self.count(count, "suggestion awaits", "suggestions await")
            + " a decision on the Needs attention page."
    }

    /// What Detect Now came to.
    public func detected(created: Int, refreshed: Int) -> String {
        "Detection found \(count(created, "new suggestion", "new suggestions")) and refreshed "
            + "\(refreshed.formatted(IntegerFormatStyle(locale: locale)))."
    }
}
