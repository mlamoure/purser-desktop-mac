import Foundation
import Testing

@testable import PurserKit

@Suite struct FeedWordsTests {
    private let values = Values.sample

    @Test func resultsInTheWebsWords() throws {
        let older = try json(
            """
            {"windows_fetched": 2, "coverage_start": "2026-06-01", "imported": 40,
             "backfill_complete": false, "qif_overlap": {}}
            """)
        #expect(
            FeedWords.olderHistory(older, values)
                == "Fetched 2 windows back to Jun 1, 2026 — 40 imported. Run again to continue.")
        let overlap = older.with([
            "qif_overlap": ["assets.checking": 3], "backfill_complete": true,
        ])
        #expect(
            FeedWords.olderHistory(overlap, values).hasSuffix(
                "All available history fetched. Manual QIF rows overlap this backfilled range and "
                    + "may be duplicates: Checking (3)."))
        let range = try json(
            """
            {"start": "2026-12-01", "end": "2026-12-24", "imported": 3, "skipped": 10,
             "accounts": ["assets.checking", "assets.savings"]}
            """)
        #expect(
            FeedWords.range(range, values)
                == "Dec 1, 2026 to Dec 24, 2026: 3 imported, 10 already in the ledger (2 accounts)."
        )
    }

    @Test func aBasisIsLearnedOrPinned() throws {
        let account = FeedAccount(
            details: try json(#"{"drift_basis_learned": "pending_inclusive"}"#))
        #expect(
            BasisChoice.all(account).map(\.title) == [
                "Auto (learned: incl. pending)", "Pin incl. pending", "Pin posted only",
            ])
        #expect(BasisChoice.all(FeedAccount(details: [:]))[0].title == "Auto")
    }

    @Test(arguments: [
        ("https://secure.plaid.com/hl/example", true), ("http://secure.plaid.com/", false),
        ("https://secure.plaid.com.example.com/", false),
        ("https://secure.plaid.com@example.com/", false),
        ("https://secure.plaid.com:8443/", false), ("https://a:b@secure.plaid.com/", false),
    ])
    func onlyPlaidsOwnPageIsOpened(_ address: String, _ opens: Bool) {
        #expect((PlaidSession.page(["url": .string(address)]) != nil) == opens)
    }

    @Test func howALinkEnded() throws {
        func words(_ text: String) throws -> String {
            PlaidSession(try json(text)).words(values)
        }
        #expect(
            try words(#"{"state": "duplicate", "institution": "Example Brokerage"}"#)
                == "Example Brokerage is already linked: use Repair on it instead.")
        #expect(
            try words(#"{"state": "duplicate"}"#)
                == "This login is already linked: use Repair on it instead.")
        #expect(
            try words(#"{"state": "failed", "outcome": "timeout"}"#)
                == "The link failed (timeout).")
        #expect(PlaidSession(try json(#"{"state": "waiting"}"#)).isWaiting)
    }

    @Test func plaidIsThereOnlyWhenTheServerHasItOn() throws {
        #expect(!ServerConfig(try json(#"{"values": {}, "plaid_enabled": false}"#)).hasPlaid)
        #expect(!ServerConfig(try json(#"{"values": {}}"#)).hasPlaid)
        #expect(ServerConfig(try json(#"{"values": {}, "plaid_enabled": true}"#)).hasPlaid)
    }
}
