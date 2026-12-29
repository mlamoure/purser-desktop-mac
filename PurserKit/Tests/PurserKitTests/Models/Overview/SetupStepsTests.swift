import Foundation
import Testing

@testable import PurserKit

@Suite struct SetupStepsTests {
    private func bank(
        _ id: String, _ org: String? = "Woodgrove Bank", mapped: Bool = false, ignored: Bool = false
    ) -> SetupSteps.BankAccount {
        .init(
            externalID: id, name: "Account \(id)", org: org, mappedAccountID: mapped ? "a" : nil,
            ignored: ignored)
    }

    private func config(_ acknowledged: String?) -> SetupSteps.Config {
        .init(encryption: .init(keyAcknowledgedAt: acknowledged))
    }

    private func kinds(_ setup: SetupSteps, done: Bool) -> [SetupSteps.Step.Kind] {
        setup.steps.filter { $0.isDone == done }.map(\.kind)
    }

    @Test func aNewServerHasEveryStepOpen() {
        let setup = SetupSteps(.init(config: config(nil), tokens: [], connections: []))
        // No bank account to map yet, so that step is left out.
        #expect(kinds(setup, done: false) == [.key, .feed, .agent])
        #expect(!setup.isFinished && setup.newAccounts.isEmpty)
    }

    @Test func aSessionIsNoAgent() {
        let one = SetupSteps(.init(tokens: [.init(kind: "session")]))
        #expect(kinds(one, done: false) == [.agent])
        #expect(SetupSteps(.init(tokens: [.init(kind: "api")])).isFinished)
    }

    @Test func aFailedReadLeavesItsStepOut() {
        let setup = SetupSteps(.init(tokens: [], connections: [nil]))
        #expect(setup.steps.map(\.kind) == [.feed, .agent])
        #expect(SetupSteps(.init()).steps.isEmpty)
    }

    @Test func mappingIsOpenUntilTheFirstAccountIsMapped() throws {
        let waiting = SetupSteps(
            .init(connections: [["1", "2", "3", "4", "5"].map { bank($0) }]))
        let step = try #require(waiting.steps.first { $0.kind == .map })
        #expect(!step.isDone && waiting.newAccounts.isEmpty)
        #expect(waiting.firstToMap == "1")
        #expect(
            step.detail
                == "Not in Purser yet: Account 1 (Woodgrove Bank), Account 2 (Woodgrove Bank), "
                + "Account 3 (Woodgrove Bank) and 2 more. "
                + "Map each to a Purser account, or ignore it.")
        let mapped = SetupSteps(
            .init(connections: [[bank("1", mapped: true), bank("2", ignored: true)]]))
        #expect(kinds(mapped, done: true) == [.feed, .map])
        #expect(mapped.firstToMap == nil)
    }

    /// Web: FirstRunChecklist.tsx, NewBankAccounts, which stands beside the checklist.
    @Test func theyAreNamedAlsoWhileAStepIsOpen() {
        var (first, second) = (bank("1"), bank("1"))
        first.connection = "a"
        second.connection = "b"
        let setup = SetupSteps(
            .init(
                config: config(nil), tokens: [],
                connections: [[bank("0", mapped: true), first], [second]]))
        #expect(!setup.isFinished)
        #expect(setup.newAccounts.map(\.bank) == ["Woodgrove Bank", "Woodgrove Bank"])
        // The same bank account by two connections is two that wait.
        #expect(setup.newAccounts.map(\.id) == ["a/1", "b/1"])
    }

    @Test func laterAccountsAreANoteOfTheirOwn() throws {
        let one = SetupSteps(
            .init(connections: [[bank("1", mapped: true)], [bank("2", nil)]]))
        #expect(one.newAccounts.map(\.name) == ["Account 2"] && one.newAccounts[0].bank == nil)
        #expect(!one.steps.contains { $0.kind == .map })
        #expect(one.newAccountsWords?.title == "1 bank account not in Purser yet")
        let two = SetupSteps(
            .init(connections: [[bank("1", mapped: true), bank("2"), bank("3")]]))
        let words = try #require(two.newAccountsWords)
        #expect(words.title == "2 bank accounts not in Purser yet")
        #expect(words.detail.hasPrefix("Your bank feed delivers these accounts, and no Purser"))
        // A failed read is never "nothing waits", and no guess either.
        #expect(
            SetupSteps(.init(connections: [[bank("1", mapped: true), bank("2")], nil]))
                .newAccounts.isEmpty)
    }
}
