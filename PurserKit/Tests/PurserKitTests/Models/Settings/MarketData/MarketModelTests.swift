import Foundation
import Testing

@testable import PurserKit

extension SettingsSuites {
    @Suite @MainActor struct MarketModelTests {
        private func model(_ bench: SettingsBench) async -> MarketModel {
            let model = MarketModel(bench.server)
            await eventually("the prices are read") {
                model.hasRead && !model.symbols.isEmpty
                    && (!model.isAdministrator || model.settings != nil)
            }
            return model
        }

        @Test func aRefusedKeyIsNotSaved() async throws {
            let bench = SettingsBench()
            let model = await model(bench)
            var form = try #require(model.stockForm())
            form.provider = "eodhd"
            #expect(!form.hasKey && !form.canTest(fallback: false))
            form.key = "bad-key"
            do {
                try await model.save(form)
                Issue.record("a refused key was saved")
            } catch {
                #expect(
                    ErrorWords(error).sentence
                        == "The key was not saved: the test failed, refused (HTTP 401).")
            }
            #expect(!bench.synthetic.writes.contains { $0.method == "PUT" })
            form.key = "good-key"
            #expect(try await model.test(form).isGood)
            try await model.save(form)
            #expect(model.settings?.provider == "eodhd")
            #expect(bench.last?.body.text("price_api_key") == "good-key")
        }

        @Test func theFallbackIsNeverTheProvider() async throws {
            let model = await model(SettingsBench())
            var form = try #require(model.stockForm())
            form.fallback = "eodhd"
            #expect(form.fallbacks == ["none", "eodhd"])
            form.provider = "eodhd"
            #expect(form.fallback == "none" && form.fallbacks == ["none", "tiingo"])
        }

        @Test func benchmarksAndClassesSaveWhole() async throws {
            let bench = SettingsBench()
            let model = await model(bench)
            try await model.save(benchmarks: [Benchmark("VT"), Benchmark("SPY")])
            #expect(model.settings?.benchmarks.first?.symbol == "VT")
            try await model.save(fund: " schb ", of: "us_stocks")
            #expect(model.settings?.classes["us_stocks"] == "SCHB")
            #expect(model.settings?.classes["bonds"] == "BND")
            try await model.restoreClasses()
            #expect(model.settings?.classes["us_stocks"] == "VTI")
        }

        @Test func aFetchSaysWhatItBrought() async throws {
            let model = await model(SettingsBench())
            try await model.fetchNow()
            #expect(model.fetched?.contains("48") == true)
            #expect(try await model.testCrypto().isGood)
        }

        @Test func aSymbolIsAddedAndRemoved() async throws {
            let bench = SettingsBench()
            let model = await model(bench)
            var form = SymbolForm(known: model.symbols)
            form.symbol = "SHOP"
            form.eodhd = "SHOP.TO"
            #expect(try await model.save(form) == nil)
            await eventually("it is listed") { model.symbols.contains { $0.symbol == "SHOP" } }
            let shop = try #require(model.symbols.first { $0.symbol == "SHOP" })
            #expect(shop.ticker("eodhd") == "SHOP.TO")
            try await model.remove(shop)
            await eventually("it is gone") { !model.symbols.contains { $0.symbol == "SHOP" } }
        }

        @Test func aMemberSeesPricesWithoutTheirSettings() async throws {
            let model = await model(SettingsBench(member: true))
            #expect(model.settings == nil && !model.status.isEmpty && model.failure == nil)
        }
    }
}
