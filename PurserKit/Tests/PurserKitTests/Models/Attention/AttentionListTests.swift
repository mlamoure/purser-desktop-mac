import Foundation
import Testing

@testable import PurserKit

extension AttentionSuites {
    /// What the list shows, how it is narrowed, and what is open.
    @MainActor @Suite struct AttentionListTests {
        @Test func everyTypeShowsItsItems() async throws {
            let bench = await AttentionBench()
            let types = try #require(bench.model.summary).types
            #expect(types.count == 15)
            #expect(bench.model.groups.map(\.id) == types.map(\.key), "the server's order")
            for group in bench.model.groups {
                #expect(!group.items.isEmpty, "\(group.id)")
                #expect(group.message == nil && !group.title.isEmpty && !group.help.isEmpty)
            }
            #expect(try bench.group("late_bills").isProblem)
            #expect(!(try bench.group("payment_variations")).isProblem)
            #expect(try bench.group("uncategorized").detail == "5 in the last 90 days · 5 in all")
            let ids = bench.model.items.map(\.id)
            #expect(Set(ids).count == ids.count, "every item has an id of its own")
            #expect(bench.model.open == bench.model.items.first, "the first one opens")
        }

        @Test func everyItemHasAtMostOneDefaultButtonAndItIsNeverDestructive() async throws {
            let bench = await AttentionBench()
            for item in bench.model.items {
                let defaults = item.buttons.filter(\.isDefault)
                #expect(defaults.count <= 1, "\(item.title)")
                #expect(!defaults.contains { $0.isDestructive }, "\(item.title)")
                #expect(Set(item.actions.map(\.title)).count == item.actions.count, "\(item.title)")
            }
        }

        @Test func levelsHoldTheServersCounts() async throws {
            let bench = await AttentionBench()
            let summary = try #require(bench.model.summary)
            #expect(bench.model.count(.attention) == summary.counted)
            #expect(bench.model.count(.recommendations) == 7 && bench.model.count(.done) == 1)
            bench.model.show(.recommendations)
            #expect(bench.model.groups.allSatisfy { $0.level == .recommendations })
            #expect(bench.model.groups.count == 4)
            bench.model.show(.done)
            #expect(bench.model.groups.map(\.id) == ["confirmed_automatically"])
            bench.model.show(.attention)
            #expect(bench.model.groups.count == 10)
            // Something of the level is open, not something out of sight.
            #expect(bench.model.open?.type == "late_bills")
        }

        @Test func anAccountNarrowsTheList() async throws {
            let bench = await AttentionBench()
            let savings = try #require(bench.model.accounts.first { $0.name == "Savings" })
            bench.model.filter(account: savings.id)
            await bench.settled()
            let entries =
                try bench.group("unmatched_entries").items + bench.group("late_bills").items
            #expect(!entries.isEmpty && entries.allSatisfy { $0.facts.hasPrefix("Savings") })
            #expect(bench.model.groups.first { $0.id == "sign_changes" } == nil)
            bench.model.filter(account: nil)
            await bench.settled()
            #expect(bench.model.groups.count == 15)
        }

        @Test func theOrderIsTheServers() async throws {
            let bench = await AttentionBench()
            bench.model.sort(.difference)
            await bench.settled()
            let titles = try bench.group("payment_variations").items.map(\.title)
            #expect(titles.first == "PowerCo")
            #expect(titles.dropFirst().first == "Alder Studio Rentals")
            bench.model.sort(.oldest)
            await bench.settled()
            #expect(try bench.group("payment_variations").items[1].title == "Example Payroll")
        }

        @Test func aLinkOpensItsItem() async throws {
            let bench = await AttentionBench()
            let match = try bench.item("Cedar Workshops")
            let card = try #require(bench.model.card(match.id))
            bench.model.show(.done)
            bench.model.show(type: "payment_variations", item: card.id)
            #expect(bench.model.level == .all && bench.model.openID == match.id)
            // The name a type had before, and the row's own id.
            let bill = try bench.item("Wingtip Hardware")
            bench.model.show(type: "late_bills", item: bill.server)
            #expect(bench.model.openID == bill.id)
            bench.model.show(type: "match", item: nil)
            #expect(bench.model.open?.type == "payment_variations")
            // One that is gone opens its type.
            bench.model.show(type: "late_bills", item: "gone")
            #expect(bench.model.open?.type == "late_bills")
        }

        @Test func aLinkMadeBeforeTheFirstAnswerStillOpens() async throws {
            let bench = await AttentionBench(waits: false)
            let id = "2aa3b53a-6409-46ec-89da-5c28ea9a2804"
            bench.model.show(type: "match", item: id)
            await bench.settled()
            #expect(bench.model.open?.title == "Cedar Workshops")
        }

        @Test func aFailedCheckSaysWhyAndCanBeTriedAgain() async throws {
            let bench = await AttentionBench(.failing, waits: false)
            #expect(bench.model.isChecking)
            await eventually("fails") { bench.model.failure != nil }
            #expect(bench.model.failure?.sentence == "The server is starting.")
            #expect(bench.model.groups.isEmpty && !bench.model.isChecking)
            bench.model.tryAgain()
            await bench.settled()
            #expect(bench.model.failure == nil && bench.model.groups.count == 15)
        }

        @Test func aTypeThatCannotBeReadSaysSoAndTheOthersStand() async throws {
            let bench = await AttentionBench(waits: false) { backend in
                backend.answer("/rules") { _ in
                    throw SyntheticRefusal(status: 500, sentence: "The rules could not be read.")
                }
            }
            await eventually("reads the rest") {
                bench.model.groups.count == 15 && !bench.model.groups.contains { $0.isReading }
            }
            let message = try #require(bench.group("rules_to_closed_accounts").message)
            #expect(message.canTryAgain)
            #expect(message.text == "Could not load the rules. The rules could not be read.")
            #expect(try !bench.group("late_bills").items.isEmpty)
        }

        /// The second page can hold the item a link is about, and must not come as a surprise.
        @Test func aTypeIsBeingReadUntilItsLastPageIsHere() async throws {
            let gate = TestPurser.Gate()
            let bench = await AttentionBench(waits: false) { backend in
                guard let summary = backend.handler(of: "/attention/summary") else { return }
                backend.answer("/attention/summary") { request in
                    let read = try summary(request).decode(JSONValue.self)
                    let types = (read["types"]?.elements ?? []).map { type in
                        guard type["key"] == "payment_variations" else { return type }
                        let kind: JSONValue = ["kind": "match", "count": .number(26)]
                        return type.with(["count": .number(26), "kinds": [kind]])
                    }
                    return try .synthetic(read.with(["types": .array(types)]))
                }
            } through: {
                SecondPageLater(backend: $0, gate: gate)
            }
            await eventually("the first page") {
                bench.model.groups.first { $0.id == "payment_variations" }?.items.isEmpty == false
            }
            #expect(try bench.group("payment_variations").isReading)
            gate.open()
            await eventually("the last page") {
                bench.model.groups.first { $0.id == "payment_variations" }?.isReading == false
            }
        }

        @Test func anEmptyListIsAllClear() async throws {
            let bench = await AttentionBench(.empty)
            #expect(bench.model.groups.isEmpty && bench.model.openID == nil)
            #expect(bench.model.clearLine == "All clear.")
            #expect(bench.model.count(.attention) == 0)
            bench.model.show(type: "late_bills", item: nil)
            await bench.settled()
            #expect(try bench.group("late_bills").message?.text == "Nothing here now.")
        }

        @Test func namesAndNeverLedgerPaths() async throws {
            let bench = await AttentionBench()
            for item in bench.model.items {
                var said = [item.title, item.facts, item.comparison?.spoken ?? ""] + item.texts
                said += item.tables.flatMap(\.rows).flatMap(\.self) + item.badges.map(\.text)
                for text in said {
                    #expect(
                        !text.contains(
                            #/(assets|liabilities|expenses|income)\.[a-z]|\d{4}-\d\d|_/#),
                        "\(item.title): \(text)")
                }
            }
        }

        @Test func voiceOverHearsBothSidesAndTheDifference() async throws {
            let bench = await AttentionBench()
            let match = try #require(bench.item("PowerCo").comparison)
            #expect(
                match.spoken
                    == "Scheduled: Dec 26, PowerCo, minus $180.00. "
                    + "Bank: Dec 23, PowerCo Pmt, minus $95.00. "
                    + "$85.00 less (47%) · 3 days early")
            for item in bench.model.items {
                guard let comparison = item.comparison else { continue }
                #expect(
                    comparison.sides.count >= 2 && !comparison.difference.isEmpty, "\(item.title)")
            }
        }
    }
}
