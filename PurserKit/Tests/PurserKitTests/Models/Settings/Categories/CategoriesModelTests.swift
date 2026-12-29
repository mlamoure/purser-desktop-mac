import Foundation
import Testing

@testable import PurserKit

extension SettingsSuites {
    @Suite @MainActor struct CategoriesModelTests {
        private func model(_ bench: SettingsBench) async -> CategoriesModel {
            let model = CategoriesModel(bench.server)
            await eventually("the tree is read") {
                !model.roots.isEmpty && (!model.isAdministrator || model.ai != nil)
            }
            return model
        }

        private func category(_ path: String, _ model: CategoriesModel) throws -> CategoryNode {
            try #require(found(path, model), "no \(path)")
        }

        private func found(_ path: String, _ model: CategoriesModel) -> CategoryNode? {
            model.roots.flatMap { $0.lines }.first { $0.path == path }
        }

        @Test func aCategoryIsAddedAndDeletedWhileUnused() async throws {
            let bench = SettingsBench()
            let model = await model(bench)
            var new = NewCategory(under: try category("expenses.food", model))
            new.name = "Snacks"
            let id = try #require(try await model.add(new))
            await eventually("it is in the tree") {
                found("expenses.food.snacks", model)?.id == id
            }
            try await model.delete(category("expenses.food.snacks", model))
            await eventually("it is gone") {
                found("expenses.food.snacks", model) == nil
            }
        }

        @Test func aUsedCategoryStaysAndTheServerSaysWhy() async throws {
            let bench = SettingsBench()
            let model = await model(bench)
            let used = try category("expenses.food.groceries", model)
            do {
                try await model.delete(used)
                Issue.record("a used category was deleted")
            } catch {
                #expect(ErrorWords(error).sentence.contains("has transactions"))
            }
        }

        /// The proof for the server's undo: the same call with the old words puts the row back.
        @Test func editingACategoryBackRestoresItExactly() async throws {
            let bench = SettingsBench()
            let model = await model(bench)
            func row(_ path: String) async throws -> JSONValue {
                try #require(
                    try await bench.server.ask(.get("/categories")).elements.first {
                        $0.text("path") == path
                    })
            }
            let plain = try #require(
                model.roots.flatMap { $0.lines }.first { $0.about.isEmpty && !$0.isRoot })
            // One with a description that goes, and one without that gets one.
            for (path, about) in [("expenses.food", ""), (plain.path, "Anything")] {
                let before = try await row(path)
                let old = try category(path, model)
                let edit = try #require(CategoryEdit(old, name: "Food", about: about))
                try await model.save(edit)
                #expect(try await row(path) != before)
                await eventually("the new name") {
                    (try? category(path, model))?.name == "Food"
                }
                let back = try #require(
                    CategoryEdit(try category(path, model), name: old.name, about: old.about))
                try await model.save(back)
                #expect(try await row(path) == before)
            }
        }

        @Test func theLimitsOfAISaveOrSayWhatIsWrong() async throws {
            let bench = SettingsBench()
            let model = await model(bench)
            #expect(try await model.save(limit: "lots") == AISettings.limitProblem)
            #expect(try await model.save(confidence: "140") == AISettings.confidenceProblem)
            #expect(bench.synthetic.writes.isEmpty)
            #expect(try await model.save(limit: "50") == nil)
            #expect(model.ai?.dailyLimit == 50)
            #expect(try await model.save(limit: "50") == nil)
            #expect(bench.synthetic.writes.count == 1)
        }

        @Test func aProvidersKeyGoesInAndOnlyThatItIsSetComesOut() async throws {
            let bench = SettingsBench()
            let model = await model(bench)
            var form = try #require(model.providerForm())
            form.provider = "openai"
            form.model = "example-model"
            form.key = "sk-example"
            #expect(try await model.findModels(form).words.hasPrefix("Could not reach"))
            #expect(try await !model.test(form).isGood)
            try await model.save(form)
            #expect(model.ai?.hasKey == true && model.ai?.provider == "openai")
            try await model.clearKey()
            #expect(bench.last?.body == ["ai_api_key": .null])
            #expect(model.ai?.hasKey == false)
        }
    }
}
