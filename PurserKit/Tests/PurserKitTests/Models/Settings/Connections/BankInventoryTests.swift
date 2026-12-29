import Foundation
import Testing

@testable import PurserKit

@Suite struct BankInventoryTests {
    private let values = Values.sample
    private let inventory = try! json(
        """
        {"connection_id": "c1", "stale_days": 4, "access_refused": null, "logins": [
          {"conn_id": "l1", "institution": "Example Bank", "issue": null, "action": null,
           "accounts": [
             {"external_id": "a1", "name": "Checking", "account": "assets.checking",
              "connected": true, "stale": false},
             {"external_id": "a2", "name": "Rewards Visa", "account": null,
              "connected": true, "stale": false}]},
          {"conn_id": "l2", "institution": "Example Credit Union",
           "issue": {"code": "con.auth", "message": "Sign in again."}, "action": null,
           "accounts": [
             {"external_id": "b1", "name": "Share Savings", "account": "assets.savings",
              "connected": true, "stale": true}]}]}
        """)

    @Test func banksThatNeedThePersonComeFirstAndWaitingAccountsLeadTheirBank() {
        let banks = BankLogin.list(inventory: inventory)
        #expect(banks[0].name == "Example Credit Union")
        #expect(banks[0].needsLogin)
        #expect(
            banks[0].words(values)
                == "Log in to this bank again in SimpleFIN Bridge; its accounts stop updating "
                + "until you do.")
        #expect(banks[1].accounts[0].name == "Rewards Visa")
        #expect(banks[1].accounts[0].isWaiting)
        #expect(banks[1].words(values) == "2 accounts")
    }

    @Test func whatAnAdministratorSeesJoinsItsAccountByID() throws {
        let discovered = [
            try json(
                #"{"external_id": "a2", "name": "Rewards Visa", "mapped_account_id": null, "ignored": true}"#
            ),
            try json(#"{"external_id": "z9", "org": "Other Bank", "name": "Loan"}"#),
        ]
        let banks = BankLogin.list(inventory: inventory, discovered: discovered)
        let bank = try #require(banks.first { $0.name == "Example Bank" })
        #expect(bank.accounts.contains { $0.isIgnored })
        #expect(bank.accounts.last?.name == "Rewards Visa", "an ignored one ends the list")
        #expect(banks.contains { $0.name == "Other Bank" })
    }

    @Test func problemsComeWorstFirst() {
        let banks = BankLogin.list(inventory: inventory)
        #expect(
            FeedConnection.problems(banks, refusal: nil, staleDays: 4, values).map(\.words) == [
                "1 bank needs a new login", "1 account not in Purser yet",
                "1 account not updated in over 4 days",
            ])
        let refused = FeedConnection.problems(
            banks, refusal: "SimpleFIN refused Purser's access.", staleDays: 4, values)
        #expect(refused[0].tone == .bad)
        #expect(refused[0].words == "SimpleFIN refused Purser's access.")
    }

    @Test func theFirstLineCountsAndSaysWhatToSeeTo() throws {
        let connection = try json(
            #"{"id": "c1", "status": "active", "last_fetch_at": "2026-12-24T06:30:00Z"}"#)
        let list = FeedConnection.list([connection], inventory: [inventory], discovered: [:])
        let daily = SyncTimes(preset: .daily, hour: 6, minute: 30)
        let now = try Timestamps().decode("2026-12-24T07:00:00Z")
        let (detail, state) = FeedConnection.overview(
            list, schedule: daily, values: values, now: now)
        #expect(
            detail?.plain
                == "1 bank connection with 2 accounts. Purser checks it every day at 6:30 AM.")
        #expect(state.words == "1 bank needs a new login")
        #expect(
            FeedConnection.overview([], schedule: nil, values: values, now: now).state.words
                == "No bank connected")
        let bare = FeedConnection.list([connection], inventory: [], discovered: [:])
        let synced = FeedConnection.overview(bare, schedule: nil, values: values, now: now)
        #expect(synced.state == FeedState("Synced 30 minutes ago", .good))
        #expect(synced.detail == "1 bank connection.")
    }

    @Test func theScheduleInWords() throws {
        #expect(SyncTimes(preset: .everySixHours).words(values) == "every 6 hours")
        #expect(SyncTimes.clock(0, 5, values).plain == "12:05 AM")
        #expect(SyncTimes.clock(13, 0, values).plain == "1:00 PM")
        let read = SyncTimes(try json(#"{"preset": "daily", "hour": 18, "minute": 5}"#))
        #expect(read == SyncTimes(preset: .daily, hour: 18, minute: 5))
        #expect(read?.body == ["preset": "daily", "hour": 18, "minute": 5])
        #expect(SyncTimes(preset: .hourly).body == ["preset": "hourly"])
        #expect(SyncTimes(try json(#"{"preset": "weekly"}"#)) == nil)
        let zone = try #require(TimeZone(identifier: "America/New_York"))
        let moment = SyncTimes.moment(7, 45, in: zone)
        #expect(
            SyncTimes(preset: .daily).at(moment, in: zone)
                == SyncTimes(preset: .daily, hour: 7, minute: 45))
    }

    @Test func messagesThatNoBankShows() throws {
        let banks = BankLogin.list(inventory: inventory)
        let new = try json(
            """
            {"last_issues": [{"code": "con.auth", "msg": "Sign in again."},
              {"code": "gen.", "msg": "Bridge was slow."}, {"code": "acct.x", "msg": "Odd account."}]}
            """)
        #expect(
            FeedConnection.messages(new, banks) == ["Bridge was slow.", "acct.x: Odd account."])
        let old = try json(#"{"last_issues": [], "last_errors": ["Timeout"]}"#)
        #expect(FeedConnection.messages(old, banks) == ["Timeout"])
    }

    @Test func aRemovedConnectionOffersNothingAndTakesNoInventory() throws {
        let removed = try json(#"{"id": "c0", "status": "disabled", "last_errors": ["Old"]}"#)
        let live = try json(#"{"id": "c1", "status": "active"}"#)
        // A session without IDs gets the inventories by place, and a removed connection has none.
        let unnamed = inventory.with(["connection_id": .null])
        let list = FeedConnection.list([removed, live], inventory: [unnamed], discovered: [:])
        #expect(list[0].isRemoved && list[0].banks.isEmpty && list[0].messages.isEmpty)
        #expect(list[0].state(values).words == "removed")
        #expect(list[1].banks.count == 2)
    }

    @Test func aPlaidLinkSaysWhatToDo() throws {
        let banks = BankLogin.list(
            inventory: try json(
                """
                {"logins": [
                  {"conn_id": "p1", "institution": "Example Brokerage", "action": "repair",
                   "other_accounts": 1, "issue": {"code": "ITEM", "message": "x"}, "accounts": []},
                  {"conn_id": "p2", "institution": "Example Brokerage", "accounts": []}]}
                """))
        #expect(
            banks.map(\.title) == ["Example Brokerage · login 1", "Example Brokerage · login 2"])
        #expect(banks[0].needsRepair && banks[0].state == FeedState("needs login", .bad))
        #expect(banks[0].words(values).hasPrefix("Repair this Plaid link"))
        #expect(
            banks[0].leftOut(values)
                == "1 bank or card account at this link is not read: this version reads only "
                + "investment accounts.")
        #expect(banks[1].leftOut(values) == nil && banks[1].state.words == "ok")
    }
}
