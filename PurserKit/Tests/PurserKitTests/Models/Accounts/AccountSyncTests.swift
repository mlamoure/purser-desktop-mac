import Foundation
import Synchronization
import Testing

@testable import PurserKit

/// The one sync action, against a server that answers when the test says so.
@MainActor @Suite struct AccountSyncTests {
    /// Counts what is sent, and holds the answer back while `isHeld`.
    private final class Bank: PurserBackend {
        private struct State {
            var answers: [(status: Int, body: String)] = []
            var sent: [String] = []
            var isHeld = false
        }
        private let state = Mutex(State())
        var sent: [String] { state.withLock { $0.sent } }

        func hold(_ on: Bool) { state.withLock { $0.isHeld = on } }
        func will(_ body: String, status: Int = 200) {
            state.withLock { $0.answers.append((status, body)) }
        }
        func send(_ request: APIRequest) async throws -> APIAnswer {
            state.withLock { $0.sent.append("\(request.method) \(request.path)") }
            while state.withLock({ $0.isHeld }) { try await Task.sleep(for: .milliseconds(2)) }
            let answer = state.withLock {
                $0.answers.isEmpty ? (200, "[]") : $0.answers.removeFirst()
            }
            return .synthetic(Data(answer.1.utf8), status: answer.0)
        }
    }

    private final class Window {}

    private let bank = Bank()
    private let clock = TestClock()
    private let window = Window()
    private var id: ObjectIdentifier { ObjectIdentifier(window) }

    @MainActor private final class Counter { var refreshes = 0 }
    private let counter = Counter()

    private func make(_ connections: [BankConnection]? = nil) -> AccountSync {
        let sync = AccountSync(client: PurserClient(bank), clock: clock) { [counter] in
            counter.refreshes += 1
        }
        sync.take(connections ?? [BankConnection(id: "c-1", provider: "simplefin")])
        return sync
    }

    private func entry(imported: Int, replaced: Int = 0) -> String {
        """
        {"connection_id": "c-1", "provider": "simplefin", "ok": true, "error": null,
         "imported": \(imported), "voided_pendings": \(replaced), "skipped": 0, "accounts": []}
        """
    }

    private let failure = """
        {"connection_id": "c-1", "provider": "simplefin", "ok": false, "error": "no answer"}
        """

    private func run(_ sync: AccountSync, _ body: String, status: Int = 200) async {
        bank.will(body, status: status)
        sync.start(.every, from: id)
        await eventually("ends") { !sync.isSyncing }
    }

    // MARK: Whether

    @Test func aSecondSyncWhileOneRunsSendsNothing() async {
        let sync = make()
        bank.hold(true)
        sync.start(.every, from: id)
        await eventually("is sent") { bank.sent.count == 1 }
        #expect(sync.isSyncing && !sync.canStart(.every))
        sync.start(.every, from: id)
        sync.start(.account("a", connection: "c-1"), from: id)
        try? await Task.sleep(for: .milliseconds(20))
        #expect(bank.sent == ["POST /connections/sync"])
        bank.hold(false)
        await eventually("ends") { !sync.isSyncing }
        #expect(sync.canStart(.every) && bank.sent.count == 1)
    }

    @Test func removedConnectionsAreLeftOut() {
        let removed = BankConnection(id: "c-2", provider: "plaid", isRemoved: true)
        let sync = make([removed])
        #expect(!sync.canStart(.every) && !sync.canStart(.account("a", connection: "c-2")))
        #expect(sync.limit(.every, Samples.values) == nil)
        sync.start(.every)
        #expect(!sync.isSyncing && bank.sent.isEmpty)
        sync.take([removed, BankConnection(id: "c-1", provider: "simplefin")])
        #expect(sync.reached(by: .every).map(\.id) == ["c-1"])
        sync.take([])
        #expect(!sync.canStart(.every))
    }

    @Test func anInertCopyAsksNoBankAndSaysWhy() {
        let sync = make()
        sync.isInert = true
        for target in [AccountSync.Target.every, .account("a", connection: "c-1")] {
            #expect(!sync.canStart(target))
            #expect(
                sync.limit(target, Samples.values)
                    == "This copy is inert: no bank syncs and no outbound calls")
            sync.start(target)
        }
        #expect(!sync.isSyncing && bank.sent.isEmpty)
    }

    @Test func itWaitsOnceEveryConnectionHasUsedTheDaysRequests() {
        let now = Samples.now
        let late = BankConnection(
            id: "1", provider: "x", nextRequest: now.addingTimeInterval(9_000))
        let soon = BankConnection(
            id: "2", provider: "x", nextRequest: now.addingTimeInterval(3_600))
        let past = BankConnection(id: "3", provider: "x", nextRequest: now.addingTimeInterval(-60))
        let free = BankConnection(id: "4", provider: "x")
        #expect(make([late, free]).canStart(.every, now: now))
        #expect(make([late, past]).canStart(.every, now: now))
        let sync = make([late, soon])
        #expect(!sync.canStart(.every, now: now))
        #expect(
            sync.limit(.every, Samples.values, now: now)?
                .replacing("\u{202F}", with: " ")
                == "Today's requests are used. Next request available Today 1:00 PM.")
        // One account's sync waits for its own connection only.
        let one = make([late, free])
        #expect(!one.canStart(.account("a", connection: "1"), now: now))
        #expect(one.canStart(.account("a", connection: "4"), now: now))
        #expect(make([]).limit(.every, Samples.values, now: now) == nil)
    }

    // MARK: Results

    @Test func theResultGoesToTheWindowThatAsked() async {
        let sync = make()
        await run(sync, "[\(entry(imported: 2))]")
        #expect(sync.results.keys.map(\.self) == [id])
        sync.clearResult(of: id)
        #expect(sync.results.isEmpty)
        bank.hold(true)
        sync.start(.every, from: id)
        sync.forget(id)
        bank.hold(false)
        await eventually("ends") { !sync.isSyncing }
        #expect(sync.results.isEmpty, "a closed window gets none")
    }

    @Test func oneAccountsConnectionIsSyncedByItself() async {
        let sync = make()
        bank.will(
            """
            {"raw_fetch_id": "r", "imported": 1, "skipped": 0, "errors": [], "unmapped_accounts": 0,
             "voided_pendings": 0, "accounts":
             [{"account_id": "a", "imported": 1, "balance_date": "2026-12-13"}]}
            """)
        sync.start(.account("a", connection: "c-1"), from: id)
        await eventually("ends") { !sync.isSyncing }
        #expect(bank.sent == ["POST /connections/c-1/sync"])
        #expect(sync.results[id]?.words(Samples.values) == "1 new transaction")
    }

    @Test func aRefusalIsTheResult() async {
        let sync = make()
        await run(sync, #"{"detail": "the bank said no"}"#, status: 422)
        #expect(sync.results[id]?.words(Samples.values) == "Sync failed: The bank said no.")
        #expect(counter.refreshes == 1)
    }

    // MARK: Reading again

    @Test func rowsAreReadAgainThreeTimes() async {
        let sync = make()
        await run(sync, "[\(entry(imported: 2))]")
        #expect(counter.refreshes == 1)
        for (count, wait) in [(2, 30), (3, 90), (4, 180)] {
            await clock.pass(.seconds(wait))
            await eventually("reads again") { counter.refreshes == count }
        }
        clock.advance(by: .seconds(600))
        try? await Task.sleep(for: .milliseconds(20))
        #expect(counter.refreshes == 4 && clock.waits.isEmpty)
    }

    @Test func replacedPendingRowsCountAsSomethingThatCame() async {
        let sync = make()
        await run(sync, "[\(entry(imported: 0, replaced: 1))]")
        await clock.pass(.seconds(30))
        await eventually("reads again") { counter.refreshes == 2 }
    }

    @Test func withNothingNewOrAFailureItReadsOnlyAtTheAnswer() async {
        for answer in [entry(imported: 0), failure] {
            let sync = make()
            let before = counter.refreshes
            await run(sync, "[\(answer)]")
            try? await Task.sleep(for: .milliseconds(20))
            #expect(counter.refreshes == before + 1 && clock.waits.isEmpty)
        }
    }

    @Test func aLaterSyncWithRowsReplacesTheReadsToCome() async {
        let sync = make()
        await run(sync, "[\(entry(imported: 2))]")
        await clock.pass(.seconds(30))
        await eventually("reads again") { counter.refreshes == 2 && clock.waits == [.seconds(90)] }
        // One that brings nothing leaves them.
        await run(sync, "[\(entry(imported: 0))]")
        #expect(clock.waits == [.seconds(90)])
        await run(sync, "[\(entry(imported: 1))]")
        await eventually("starts over") { clock.waits == [.seconds(30)] }
    }

    @Test func signingOutEndsEverything() async {
        let sync = make()
        await run(sync, "[\(entry(imported: 2))]")
        await eventually("waits") { clock.waits == [.seconds(30)] }
        bank.hold(true)
        sync.start(.every, from: id)
        sync.stop()
        bank.hold(false)
        await eventually("no read is to come") { clock.waits.isEmpty }
        try? await Task.sleep(for: .milliseconds(20))
        #expect(counter.refreshes == 1 && sync.results.isEmpty && !sync.isSyncing)
    }
}
