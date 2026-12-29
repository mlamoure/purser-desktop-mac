import Foundation
import Testing

@testable import PurserKit

extension SettingsSuites {
    @Suite @MainActor struct ConnectionsModelTests {
        private func model(_ bench: SettingsBench) async -> ConnectionsModel {
            let model = ConnectionsModel(bench.server)
            await eventually("the banks are read") {
                model.connections.count == 2 && !model.connections[0].accounts.isEmpty
                    && (!model.isAdministrator
                        || model.connections.allSatisfy { $0.accounts.contains { $0.hasDetails } }
                            && model.config != nil
                            && model.mapping(model.connections[0].accounts[0]) != nil)
            }
            return model
        }

        private func account(_ name: String, _ model: ConnectionsModel) throws -> FeedAccount {
            try #require(found(name, model), "no \(name)")
        }

        private func found(_ name: String, _ model: ConnectionsModel) -> FeedAccount? {
            model.connections.flatMap { $0.accounts }.first { $0.name == name }
        }

        /// Other reads that succeed do not hide it.
        @Test func balancesThatCouldNotBeReadSaySoOnTheirConnection() async throws {
            let bench = SettingsBench { backend in
                backend.answer("/connections/{id}/discovered") { _ in
                    throw SyntheticRefusal(
                        status: 409, sentence: "no fetches yet; sync the connection first")
                }
            }
            let model = ConnectionsModel(bench.server)
            await eventually("each says why") {
                model.config != nil && model.connections.count == 2
                    && model.connections.allSatisfy { $0.unread != nil }
            }
            #expect(
                model.connections[0].state(.sample)
                    == FeedState(
                        "Could not load bank balances and mappings. "
                            + "No fetches yet; sync the connection first.", .bad))
            #expect(model.failure == nil)
        }

        @Test func aBankAccountBecomesANewAccountAsProposed() async throws {
            let bench = SettingsBench()
            let model = await model(bench)
            let visa = try account("Example Rewards Visa", model)
            #expect(visa.isWaiting)
            let mapping = try #require(model.mapping(visa))
            #expect(mapping.isNew && mapping.type == "credit_card" && mapping.startsFromBalance)
            try await model.map(mapping, in: model.connections[0])
            #expect(bench.last?.call == "POST /connections/\(model.connections[0].id)/map")
            #expect(bench.last?.body["create"]?.text("path") == "liabilities.example_rewards_visa")
            await eventually("it is mapped") {
                found("Example Rewards Visa", model)?.mappedID != nil
            }
            #expect(
                try model.name(of: account("Example Rewards Visa", model)) == "Example Rewards Visa"
            )
        }

        @Test func anAccountIsIgnoredAndTrackedAgain() async throws {
            let bench = SettingsBench()
            let model = await model(bench)
            let club = try account("Holiday Club", model)
            #expect(club.isIgnored)
            try await model.setIgnored(false, club, in: model.connections[0])
            await eventually("it waits again") {
                found("Holiday Club", model)?.isWaiting == true
            }
            #expect(bench.last?.body == ["external_id": "Club", "ignored": false])
        }

        @Test func aConnectionIsAddedWithATokenOrRefusedInTheServersWords() async throws {
            let bench = SettingsBench()
            let model = await model(bench)
            await #expect(throws: SettingsProblem("Setup token is not valid base64.")) {
                try await model.add(setupToken: "not a token")
            }
            let token = Data("https://bank.example.com".utf8).base64EncodedString()
            try await model.add(setupToken: " \(token)\n")
            await eventually("the new one is there") { model.connections.count == 3 }
        }

        @Test func removingNamesTheAccountsThatBecomeManual() async throws {
            let bench = SettingsBench()
            let model = await model(bench)
            #expect(model.accounts(fedBy: model.connections[0]) == ["Joint Checking", "Savings"])
            let said = try await model.remove(model.connections[0])
            #expect(said.contains("Joint Checking") && said.contains("Savings"))
            await eventually("it no longer syncs") { model.connections[0].isRemoved }
        }

        @Test func aScheduleAndTheStaleDaysSaveAtOnce() async throws {
            let bench = SettingsBench()
            let model = await model(bench)
            #expect(model.config?.schedule == SyncTimes(preset: .daily, hour: 6, minute: 30))
            try await model.save(SyncTimes(preset: .hourly))
            #expect(bench.last?.call == "PUT /config")
            #expect(model.config?.schedule?.preset == .hourly)
            try await model.save(staleDays: 9)
            #expect(model.config?.staleDays == 9)
        }

        @Test func historyAndARangeSayWhatTheyBrought() async throws {
            let bench = SettingsBench()
            let model = await model(bench)
            #expect(try await !model.fetchOlder(model.connections[0]).isEmpty)
            let start = try #require(LedgerDay("2026-11-27"))
            let end = try #require(LedgerDay("2026-12-27"))
            #expect(try await !model.fetch(from: start, to: end, model.connections[0]).isEmpty)
            #expect(bench.last?.body == ["start": "2026-11-27", "end": "2026-12-27"])
        }

        // Web: FeedStatus.tsx, RefetchCard.
        @Test func aRangeIsFetchedForTheChosenAccountsAlone() async throws {
            let bench = SettingsBench()
            let model = await model(bench)
            let targets = model.fetchTargets(model.connections[0])
            #expect(targets.map(\.name) == ["Joint Checking", "Savings"])
            let joint = try account("Joint Checking", model)
            #expect(targets[0].id == joint.path)
            let day = try #require(LedgerDay("2026-12-27"))
            _ = try await model.fetch(
                from: day, to: day, accounts: [targets[0].id], model.connections[0])
            #expect(
                bench.last?.body == [
                    "start": "2026-12-27", "end": "2026-12-27",
                    "accounts": [.string(targets[0].id)],
                ])
        }

        @Test func aBasisIsPinnedAndLeftToPurserAgain() async throws {
            let bench = SettingsBench()
            let model = await model(bench)
            let joint = try account("Joint Checking", model)
            #expect(model.compared(model.connections[0]).contains(joint))
            try await model.setBasis(.postedOnly, of: joint)
            await eventually("it is pinned") {
                found("Joint Checking", model)?.isPinned == true
            }
            try await model.setBasis(nil, of: joint)
            #expect(bench.last?.body == ["drift_basis_override": .null])
            await eventually("it is not") {
                found("Joint Checking", model)?.isPinned == false
            }
        }

        @Test func aMemberSeesTheBanksWithoutBalancesOrSettings() async throws {
            let bench = SettingsBench(member: true)
            let model = await model(bench)
            #expect(model.config == nil && model.failure == nil)
            #expect(!model.connections.flatMap { $0.accounts }.contains { $0.hasDetails })
        }
    }
}
