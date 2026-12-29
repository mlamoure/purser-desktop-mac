import Foundation
import Testing

@testable import PurserKit

extension SettingsSuites {
    @Suite @MainActor struct RulesModelTests {
        private func model(_ bench: SettingsBench) async -> RulesModel {
            let model = RulesModel(bench.server)
            await eventually("the rules are read with their names") {
                !model.accounts.isEmpty
                    && model.rules(.categorize).contains { $0.sentence.contains("Groceries") }
            }
            return model
        }

        private func rule(_ state: Rule.State, _ model: RulesModel) throws -> Rule {
            try #require(model.rules(.transfers).first { $0.state == state })
        }

        @Test func theyAreListedByKindWithTheDeletedLast() async throws {
            let model = await model(SettingsBench())
            let kinds = Rule.Kind.allCases.map { model.rules($0).count }
            #expect(kinds.allSatisfy { $0 > 0 })
            let states = model.rules(.categorize).map(\.state)
            #expect(states.last == .deleted && states.first != .deleted)
            #expect(!model.rules(.categorize, deleted: false).contains { $0.state == .deleted })
        }

        @Test func activatingATransferRuleAsksWithTheServersCount() async throws {
            let bench = SettingsBench()
            let model = await model(bench)
            let draft = try rule(.draft, model)
            let asked = try #require(try await model.set(draft, .active))
            #expect(
                draft.sentence.plain.hasSuffix(
                    "of exactly $60.00, up to 3 days apart, from Oct 28, 2026"))
            #expect(asked.count == 3 && asked.button == "Link 3 pairs and Activate")
            #expect(try rule(.draft, model).id == draft.id)
            #expect(try await model.set(draft, .active, confirming: asked.count) == nil)
            #expect(bench.last?.body == ["state": "active", "confirm_links": 3])
            await eventually("it is active") {
                model.rules.first { $0.id == draft.id }?.state == .active
            }
        }

        @Test func pausingAndDeletingAskNothing() async throws {
            let bench = SettingsBench()
            let model = await model(bench)
            let active = try rule(.active, model)
            #expect(try await model.set(active, .paused) == nil)
            #expect(try await model.set(active, .deleted) == nil)
            await eventually("it is deleted") {
                model.rules.first { $0.id == active.id }?.state == .deleted
            }
        }

        @Test func aWiderTransferRuleAsksAgainBeforeItLinks() async throws {
            let bench = SettingsBench()
            let model = await model(bench)
            var form = TransferRuleForm(try rule(.active, model))
            #expect(form.amount == Money("45.00") && form.days == "3")
            #expect(model.accounts.contains { $0.id == form.one })
            form.amount = nil
            let asked = try #require(try await model.save(form))
            #expect(asked.count == 2 && asked.button == "Link 2 pairs and Save")
            #expect(try await model.save(form, confirming: 2) == nil)
        }

        @Test func nothingToLinkIsNotAsked() async throws {
            let bench = SettingsBench { backend in
                backend.answer("/rules/{id}/state") { request in
                    guard request.json.number("confirm_links") == 0 else {
                        throw SyntheticRefusal(
                            status: 422,
                            sentence: "activating this transfer_link rule would link 0 historical "
                                + "pair(s); re-send with confirm_links=0 to proceed")
                    }
                    return try .synthetic([:])
                }
            }
            let model = await model(bench)
            #expect(try await model.set(rule(.draft, model), .active) == nil)
        }

        @Test func aLinkIsUndoneAndLeavesTheList() async throws {
            let bench = SettingsBench()
            let model = await model(bench)
            let active = try rule(.active, model)
            let links = try await model.links(of: active)
            #expect(links.count == 3)
            try await model.undo(links[0])
            #expect(try await model.links(of: active).count == 2)
        }
    }
}
