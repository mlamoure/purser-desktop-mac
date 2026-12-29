import Foundation
import Testing

@testable import PurserKit

/// A coin worth a fraction of a cent. The household's fund is made one: a coin with lots.
@MainActor @Suite(.serialized) struct HoldingCoinTests {
    private static let paths = [
        "/holdings/portfolio", "/investments/performance", "/accounts/{id}/holdings/summary",
        "/accounts/{id}/positions", "/positions/{id}", "/positions/{id}/lots", "/lots/{id}",
    ]

    /// Every price is a fraction of a cent, and everything held is a coin.
    nonisolated private static func coin(_ value: JSONValue) -> JSONValue {
        switch value {
        case .array(let all): return .array(all.map(coin))
        case .object(var members):
            for (key, value) in members {
                members[key] =
                    switch key {
                    case "price", "current_basis_per_share":
                        value == .null ? value : "0.0000123400"
                    case "kind" where value == "security": "crypto"
                    default: coin(value)
                    }
            }
            return .object(members)
        default: return value
        }
    }

    private let session: AppSession

    init() async throws {
        let backend = SyntheticBackend(rows: 200, scene: .investments)
        for path in Self.paths {
            let read = try #require(backend.handler(of: path))
            backend.answer(path) { request in
                let answer = try read(request)
                guard request.method == "GET" else { return answer }
                var coin = Self.coin(try answer.decode(JSONValue.self))
                if path == "/lots/{id}" {
                    let price: JSONValue = "0.0000123400"
                    coin = coin.with([
                        "opened_quantity": "10",
                        "opening": [
                            "kind": "buy", "occurred_on": "2024-07-09", "quantity": "10",
                            "price": price, "fees": "0.5000",
                        ],
                        "disposition_rows": [
                            [
                                "id": "d", "event_id": "e", "lot_id": "l", "event_kind": "sell",
                                "disposed_on": "2026-12-01", "quantity": "1", "price": price,
                                "cost_basis": "1.0000", "proceeds": "2.0000",
                                "realized_gain": "1.0000", "term": "long", "method": "fifo",
                                "live": true,
                            ]
                        ],
                    ])
                }
                return try .synthetic(coin)
            }
        }
        session = AppSession(household: backend)
        session.start()
        await eventually("the session") { [session] in
            session.today != nil && !session.accounts.isEmpty && session.person != nil
        }
    }

    private var choices: InvestmentChoices { InvestmentChoices(preferences: MemoryDefaults()) }

    @Test func itsPriceIsReadInTheChartAndItsLots() async throws {
        let model = try #require(
            HoldingPageModel(
                account: HoldingsModelTests.plan, symbol: "EXTM", choices: choices,
                session: session))
        model.start()
        await eventually("the page") { model.chart != nil && !model.lotRows.isEmpty }
        model.mode = .price
        let chart = try #require(model.chart)
        #expect(chart.steps.last?.card.rows.first?.value == "$0.00001234")
        #expect(chart.steps.last?.card.rows.first?.spoken == "$0.00001234")
        #expect(chart.summary.contains("$0.00001234 on "))

        let lot = model.lot(try #require(model.lotRows.first?.lot))
        await eventually("the lot") { lot.hasRead }
        #expect(lot.tiles[1].detail == "$0.00001234 a share")
        #expect(lot.facts.first { $0.label == "Price" }?.value == "$0.00001234")
        #expect(lot.facts.first { $0.label == "Fees" }?.value == "$0.50")
        #expect(lot.history.first?.lines.first?.contains("at $0.00001234 ") == true)
        #expect(lot.history.last?.lines.first?.hasSuffix("$0.00001234 a share") == true)
    }

    @Test func itsPriceIsReadInTheOutline() async throws {
        let model = try #require(
            HoldingsModel(account: HoldingsModelTests.plan, choices: choices, session: session))
        model.start()
        await eventually("the holdings") { !model.rows.isEmpty }
        func fund() -> HoldingsRow? { model.rows.first { $0.symbol == "EXTM" } }
        model.open(try #require(fund()?.position))
        await eventually("its lots") { fund()?.children?.count == 4 }
        #expect(fund()?.children?.first?.cells[.price]?.text == "$0.00001234 cost")
    }
}
