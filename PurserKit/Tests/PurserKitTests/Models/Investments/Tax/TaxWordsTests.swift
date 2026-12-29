import Foundation
import PurserAPI
import Testing

@testable import PurserKit

/// The sentences and requests of the tax view, as the web app and the Linux client have them.
@MainActor struct TaxWordsTests {
    private let words = TaxWords(currency: "USD", values: testValues)
    private let sell = SellWords(currency: "USD", values: testValues)

    private func read<T: Decodable>(_ type: T.Type, _ json: JSONValue) throws -> T {
        try Coding.decoder.decode(type, from: Coding.encoder.encode(json))
    }

    private func holding(_ changes: [String: JSONValue]) throws -> TaxHolding {
        let usual: JSONValue = [
            "account_id": "a", "account_name": "Example Brokerage", "position_id": "p",
            "symbol": "EXCO", "name": nil, "quantity": "30", "market_value": "100.00",
            "lot_count": 2, "lots_cost_basis": "50.00", "lots_value": "60.00",
            "short_term_gain": "0", "long_term_gain": "10.00", "not_in_lot": "0",
            "over_count": "0", "lots_without_gain": 0,
        ]
        return try read(TaxHolding.self, usual.with(changes))
    }

    // MARK: The view

    @Test func theFiguresSayWhatTheWebSays() throws {
        let read = try read(
            TaxSummary.self,
            [
                "year": 2026, "years": [2026], "as_of": "2026-12-24", "accounts": [],
                "left_out": [],
                "sold": [
                    "gain": "0.00", "short_term_gain": "0.00", "long_term_gain": "0.00",
                    "unknown_term_gain": "0.00", "sales": 0, "without_gain": 0, "without_term": 2,
                ],
                "not_sold": [
                    "gain": "1268.40", "short_term_gain": "353.64", "long_term_gain": "914.76",
                    "lots": 7,
                ],
                "income": [
                    "total": "12.50", "dividends": "12.00", "interest": "0.50",
                    "uncategorized_rows": 1,
                ],
                "losses": [
                    "gain": "0.00", "short_term_gain": "0", "long_term_gain": "0", "lots": 0,
                ],
                "excluded": [
                    "not_in_lot": [], "over_count": [], "without_lots": 0, "no_cost_lots": 0,
                    "no_price_lots": 0,
                ],
                "turning_long": [],
            ])
        let tiles = words.tiles(read).map(\.tile)
        #expect(tiles[0].label == "Sold in 2026" && tiles[0].value == "$0.00")
        #expect(
            tiles[0].detail == "short-term $0.00 · long-term $0.00 · 2 lots with no term")
        #expect(tiles[1].value == "+$1,268.40" && tiles[1].tone == .positive)
        #expect(tiles[1].detail == "short-term +$353.64 · long-term +$914.76")
        #expect(
            tiles[2].detail
                == "dividends $12.00 · interest $0.50 · 1 uncategorized row not counted")
        #expect(tiles[3].detail == "no lot is worth less than cost")
    }

    @Test func whatIsLeftOutNamesItsAccounts() throws {
        let ira: JSONValue = [
            "account_id": "i", "name": "Example IRA", "tax_treatment": "tax_deferred",
        ]
        #expect(
            words.leftOut([try read(Components.Schemas.TaxAccountOut.self, ira)])
                == "Left out: Example IRA (tax-deferred)")
        #expect(words.leftOut([]) == nil)
        let unsold = try read(
            TaxUnsold.self,
            [
                "view": "holding", "holdings": [], "lots": [], "total": 0, "next_cursor": nil,
                "as_of": "2026-12-24", "left_out": [],
                "accounts": [
                    ["account_id": "b", "name": "Example Brokerage", "tax_treatment": "taxable"]
                ],
                "totals": [
                    "rows": 0, "cost_basis": "0", "value": "0", "short_term_gain": "0",
                    "long_term_gain": "0",
                ],
                "excluded": [
                    "not_in_lot": [
                        ["account_id": "b", "symbol": "EXTM", "quantity": "40.0000000000"]
                    ],
                    "over_count": [["account_id": "b", "symbol": "EXOL", "quantity": "2"]],
                    "without_lots": 2, "no_cost_lots": 1, "no_price_lots": 0,
                ],
            ])
        #expect(
            words.excluded(unsold)
                == "Not in the totals: 40 EXTM shares not in a lot (Example Brokerage) · EXOL: "
                + "lots hold more than Example Brokerage reports · 1 lot with no cost")
    }

    @Test func aHoldingSaysWhetherItsLotsCount() throws {
        #expect(words.lots(try holding(["lot_count": 0])) == "No lots")
        #expect(words.lots(try holding(["lot_count": 7])) == "7 lots")
        #expect(words.lots(try holding(["over_count": "1"])) == "not counted")
        #expect(words.lots(try holding(["lot_count": 0, "over_count": "1"])) == "not counted")
        #expect(
            words.notes(try holding(["not_in_lot": "9.0000", "lots_without_gain": 1]))
                == "9 shares not in a lot · 1 lot without a gain; value and cost count the lots "
                + "with a gain")
        #expect(words.notes(try holding(["lot_count": 0, "not_in_lot": "9"])) == nil)
    }

    @Test func aLotSaysWhenItTurnsLongTerm() {
        #expect(words.wait(from: "2026-12-24", to: "2027-03-16") == "in 82 days")
        #expect(words.wait(from: "2026-12-24", to: "2026-12-25") == "in 1 day")
        #expect(words.term(isLong: false, longFrom: "2027-03-16") == "long-term from Mar 16, 2027")
        #expect(words.term(isLong: false, longFrom: nil) == "Short")
        #expect(words.term(isLong: true, longFrom: nil) == "Long")
        #expect(words.source("2026-12-01") == "lots imported from the broker as of Dec 1, 2026")
        #expect(words.source(nil) == "no lots imported from the broker")
    }

    // MARK: The agent

    @Test func anAnchorNamesTheViewAndNoFigure() throws {
        #expect(
            TaxAnchor.view(.group("brokerage"), year: 2025, part: .soldTable)
                == [
                    "kind": "tax_summary", "group": "brokerage", "year": 2025, "part": "sold_table",
                ])
        #expect(
            TaxAnchor.view(.account("a"), year: nil, part: .unsoldTable, view: .losses)
                == [
                    "kind": "tax_summary", "account_id": "a", "part": "unsold_table",
                    "view": "losses",
                ])
        // The row's account, and never the page's group.
        #expect(
            TaxAnchor.holding(account: "a", symbol: "EXCO", year: 2026)
                == [
                    "kind": "tax_summary", "account_id": "a", "year": 2026,
                    "part": "unsold_holding", "symbol": "EXCO",
                ])
    }

    @Test func aSaleIsNamedByOneIdentifier() throws {
        func sale(_ disposition: JSONValue, _ event: JSONValue) throws -> TaxSale {
            try read(
                TaxSale.self,
                [
                    "id": "s", "disposition_id": disposition, "event_id": event,
                    "capture_id": nil, "origin": "event", "account_id": "a",
                    "account_name": "Example Brokerage", "position_id": "p", "symbol": "EXCO",
                    "lot_id": nil, "quantity": "1", "acquired_on": nil,
                    "disposed_on": "2026-05-01", "proceeds": "10.00", "cost_basis": nil,
                    "realized_gain": nil, "term": nil, "cost_source": nil,
                    "wash_sale_adjustment": nil,
                ])
        }
        #expect(
            TaxAnchor.sale(try sale("d", "e"), year: 2026)
                == ["kind": "sale", "disposition_id": "d", "year": 2026])
        #expect(
            TaxAnchor.sale(try sale(nil, "e"), year: 2026)
                == ["kind": "sale", "event_id": "e", "year": 2026])
    }

    // MARK: What if I sell

    @Test func sharesAreANumberAboveZero() {
        for (typed, sent) in [("50", "50"), ("0.5", "0.5"), ("12.25", "12.25"), ("1,000", "1000")] {
            #expect(sell.shares(typed) == sent, "\(typed)")
        }
        for wrong in ["", "0", "0.00", "-3", "abc", "2x", "$5", "3*4", "1.12345678901"] {
            #expect(sell.shares(wrong) == nil, "\(wrong)")
        }
    }

    @Test func aQuestionNamesAMethodOrTheLots() {
        #expect(
            SaleAsked(quantity: "50", way: .fifo).body == ["quantity": "50", "method": "fifo"])
        let asked = SaleAsked(
            quantity: "25", way: .choose,
            pieces: [.init(lot: "lot-1", quantity: "21"), .init(lot: "unallocated", quantity: "4")])
        #expect(
            asked.body == [
                "quantity": "25",
                "lots": [
                    ["lot_id": "lot-1", "quantity": "21"],
                    ["lot_id": "unallocated", "quantity": "4"],
                ],
            ])
        #expect(
            TaxAnchor.estimate(position: "p", SaleAsked(quantity: "50", way: .hifo))
                == [
                    "kind": "sell_estimate", "position_id": "p", "quantity": "50",
                    "method": "hifo",
                ])
    }

    @Test func aHoldingWithoutLotsSaysWhy() throws {
        #expect(
            SellWords.noEstimate(try holding(["position_id": nil, "lot_count": 0])) == "No lots")
        #expect(
            SellWords.noEstimate(try holding(["over_count": "2"]))
                == "Its lots hold more than the account reports")
        #expect(SellWords.noEstimate(try holding([:])) == nil)
    }

    private func estimate(_ changes: [String: JSONValue] = [:]) throws -> SellEstimate {
        let usual: JSONValue =
            [
                "position_id": "p", "account_id": "a", "account_name": "Example Brokerage",
                "symbol": "EXCO", "as_of": "2026-12-24", "lots_only": true,
                "not_in_lot": "10.0000", "count": "157", "beyond_lots": "3", "lot_shares": "147",
                "from_tomorrow": "2", "holdings_source": "feed", "reason": "no_price",
                "no_basis_lots": 1, "method": "fifo", "quantity": "150", "estimated": "147",
                "price": nil, "price_as_of": nil, "proceeds": nil, "cost_basis": nil, "gain": nil,
                "terms": nil, "unallocated": nil, "lots": [],
            ]
        return try read(SellEstimate.self, usual.with(changes))
    }

    /// A coin can cost less than a cent, and is not free. Below 1 no place is rounded away.
    @Test func aPriceBelowOneShowsInFull() throws {
        for (price, words) in [
            ("0.0000123400", "at $0.00001234 a share"), ("0.0049", "at $0.0049 a share"),
            ("0.0075", "at $0.0075 a share"), ("0.0149", "at $0.0149 a share"),
            ("0.9900", "at $0.99 a share"), ("0.98765", "at $0.98765 a share"),
            ("1.00", "at $1.00 a share"), ("0.01", "at $0.01 a share"),
            ("258.5500", "at $258.55 a share"),
            ("1.23456", "at $1.23 a share"), ("0.0000", "at $0.00 a share"),
        ] {
            #expect(sell.tiles(try estimate(["price": .string(price)]))[0].detail == words)
        }
    }

    @Test func theNotesAreTheWebs() throws {
        let found = try estimate()
        #expect(
            sell.notes(found, way: .fifo) == [
                "10 of 157 EXCO shares are not in a lot. This estimate draws on lots only; a sale "
                    + "recorded in Purser names which shares it sells.",
                "Only 147 shares are in lots. The estimate covers those.",
                "2 shares are in lots captured today; a sale can draw on them from tomorrow.",
                "Your broker's own lot method decides which shares a sale uses.",
                "No close yet: no proceeds or gain.",
                "1 lot has no cost: left out of the gains.",
            ])
        #expect(sell.notes(found, way: .choose).count == 5)
        #expect(sell.summary(found) == "Estimate: no close yet, so no proceeds or gain.")
        #expect(sell.tiles(found).map(\.value) == [Values.missing, Values.missing, Values.missing])
    }
}
