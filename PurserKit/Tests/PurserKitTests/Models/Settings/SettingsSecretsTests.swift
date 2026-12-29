import Foundation
import Testing

@testable import PurserKit

/// The keys and tokens typed in the Settings sheets for connections, AI and prices.
extension SettingsSuites {
    @Suite @MainActor struct SettingsSecretsTests {
        // MARK: A key belongs to one provider

        private func aiForm(_ provider: String, _ address: String) -> AIProviderForm {
            AIProviderForm(
                AISettings(
                    ServerConfig([
                        "ai_api_key_set": false,
                        "values": [
                            "ai_provider": .string(provider), "ai_base_url": .string(address),
                        ],
                    ])))
        }

        @Test func aPriceKeyIsNeverSentToAnotherProvider() async throws {
            let bench = SettingsBench()
            let model = MarketModel(bench.server)
            await eventually("the settings are read") { model.settings != nil }
            var form = try #require(model.stockForm())
            #expect(form.provider == "tiingo")
            form.key = "good-tiingo-key"
            // Choosing the same one again changes nothing.
            form.provider = "tiingo"
            #expect(form.key == "good-tiingo-key")
            form.provider = "eodhd"
            #expect(form.key.isEmpty && !form.canTest(fallback: false))
            _ = try await model.test(form)
            #expect(bench.last?.body["api_key"] == nil)
            try await model.save(form)
            #expect(bench.last?.body["price_api_key"] == nil)

            form.fallback = "tiingo"
            form.fallbackKey = "good-tiingo-key"
            // The fallback becomes the provider, and is none now.
            form.provider = "tiingo"
            #expect(form.fallback == "none" && form.fallbackKey.isEmpty && form.key.isEmpty)
        }

        @Test func anAIKeyIsNeverSentToAnotherProviderOrAddress() {
            var form = aiForm("openai", AISettings.hostedAddress)
            form.key = "good-hosted-key"
            form.model = "example-model"
            form.address = AISettings.hostedAddress + "/ "
            #expect(form.key == "good-hosted-key", "it is the same address")
            form.address = "https://model.example.com/v1"
            #expect(form.key.isEmpty && form.check["api_key"] == nil)
            form.key = "good-local-key"
            form.provider = "anthropic"
            #expect(form.key.isEmpty && form.changes["ai_api_key"] == nil)
        }

        // MARK: Nothing repeats a secret

        private let address = "https://secure.plaid.com/hl/synthetic-visit-5c2e"
        /// Made here, so that no scan takes this file for one that leaks a key.
        private let secrets = ["setup", "price", "spare", "ai", "client", "plaid"].map {
            "synthetic-\($0)-value"
        }

        /// A server that takes nothing and repeats all it was sent, in a refusal or in an answer.
        private func echo(answers: Bool) -> SettingsBench {
            SettingsBench { backend in
                for path in [
                    "/connections", "/config", "/prices/test", "/config/ai/test",
                    "/config/ai/models", "/plaid/keys",
                ] {
                    let earlier = backend.handler(of: path)
                    backend.answer(path) { request in
                        if request.method == "GET", let earlier { return try earlier(request) }
                        let said = String(
                            decoding: try JSONEncoder().encode(request.json), as: UTF8.self)
                        guard answers else { throw SyntheticRefusal(status: 422, sentence: said) }
                        return try .synthetic([
                            "ok": false, "reason": .string(said), "message": .string(said),
                            "warning": .string(said),
                        ])
                    }
                }
            }
        }

        private func told(_ act: () async throws -> String) async -> [String] {
            do { return [try await act()] } catch {
                let words = ErrorWords(error)
                return ["\(error)", String(reflecting: error), words.sentence, words.details ?? ""]
            }
        }

        @Test(arguments: [false, true])
        func noSecretIsLoggedStoredOrRepeated(answers: Bool) async throws {
            let bench = echo(answers: answers)
            let market = MarketModel(bench.server)
            let categories = CategoriesModel(bench.server)
            let connections = ConnectionsModel(bench.server)
            await eventually("the settings are read") {
                market.settings != nil && categories.ai != nil
            }
            var stocks = try #require(market.stockForm())
            stocks.key = secrets[1]
            stocks.fallback = "eodhd"
            stocks.fallbackKey = secrets[2]
            var ai = try #require(categories.providerForm())
            ai.provider = "anthropic"
            ai.key = secrets[3]

            var shown: [String] = []
            shown += await told { "\(try await market.test(stocks))" }
            shown += await told { "\(try await market.test(stocks, fallback: true))" }
            shown += await told { "\(try await market.save(stocks))" }
            shown += await told { "\(try await categories.test(ai))" }
            shown += await told { "\(try await categories.findModels(ai))" }
            if !answers {
                shown += await told { "\(try await connections.add(setupToken: secrets[0]))" }
                shown += await told { "\(try await categories.save(ai))" }
                shown += await told {
                    "\(try await connections.savePlaid(clientID: secrets[4], secret: secrets[5], environment: "sandbox"))"
                }
                #expect(shown.contains("Check the form values."))
            }
            let visit = PlaidVisit([
                "id": "synthetic-link", "state": "waiting", "url": .string(address),
            ])
            #expect(visit.page?.absoluteString == address)
            for value in [stocks, ai, visit, [visit.opening(visit.page)]] as [Any] {
                shown += ["\(value)", String(reflecting: value)]
                var dumped = ""
                dump(value, to: &dumped)
                shown.append(dumped)
            }

            let log = await LogReport.collect(serverVersion: nil)
            let defaults = "\(UserDefaults.standard.dictionaryRepresentation())"
            for secret in secrets + [address] {
                #expect(!log.contains(secret) && !defaults.contains(secret))
                #expect(!shown.contains { $0.contains(secret) }, "\(secret)")
            }
            // The report masks a token it finds, so a masked one would be a token that was logged.
            #expect(!log.contains("[masked]"))
        }

        @Test func aRefusalWithoutTheKeyIsTheServersOwn() async throws {
            let bench = SettingsBench { backend in
                backend.answer("/plaid/keys") { _ in
                    throw SyntheticRefusal(status: 409, sentence: "Remove the links first.")
                }
            }
            let model = ConnectionsModel(bench.server)
            do {
                try await model.savePlaid(
                    clientID: secrets[4], secret: secrets[5], environment: "sandbox")
                Issue.record("refused keys were saved")
            } catch {
                #expect(ErrorWords(error).sentence == "Remove the links first.")
            }
        }
    }
}
