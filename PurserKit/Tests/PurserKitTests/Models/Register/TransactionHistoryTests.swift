import Foundation
import Testing

@testable import PurserKit

@Suite struct TransactionHistoryTests {
    private func history(
        created: String = "null", changes: String = "[]", incomplete: Bool = false,
        audit: Bool = false
    ) throws -> TransactionHistory {
        try Coding.decoder.decode(
            TransactionHistory.self,
            from: Data(
                """
                {"created":\(created),"changes":\(changes),"next_cursor":null,
                "retention_days":180,"may_be_incomplete":\(incomplete),
                "can_open_audit_log":\(audit)}
                """.utf8))
    }

    private func created(_ source: String, _ rest: String) throws -> TransactionHistory.Origin {
        try history(
            created: #"{"at":"2026-12-10T10:00:00Z","source":"\#(source)",\#(rest)}"#
        ).origin(sampleValues)
    }

    @Test func aBankRowNamesItsFeed() throws {
        let origin = try created(
            "bank_feed",
            #""feed":{"provider":"simplefin","connection":"Contoso Bank","#
                + #""synced_at":"2026-12-10T11:30:00Z"},"bank_text":"POS 4417 CONTOSO""#)
        #expect(origin.who == "From the bank feed" && origin.how == "Contoso Bank · SimpleFIN")
        #expect(origin.when?.hasPrefix("Synced ") == true)
        #expect(origin.text == "Bank text: POS 4417 CONTOSO")
    }

    @Test func aPersonATokenAFileAndPurser() throws {
        let you = #""actor":{"kind":"person","is_you":true}"#
        #expect(try created("person", you).who == "You")
        #expect(try created("person", you).how == "Signed in to the Purser UI")
        let token = try created(
            "api_token",
            #""actor":{"kind":"api_token","is_you":false,"token":{"name":"budget-agent"},"#
                + #""user":{"name":"Alex","is_you":false}}"#)
        #expect(token.who == "budget-agent (Alex's)" && token.how == "API token")
        let file = try created(
            "file_import",
            #""file":{"format":"qif","imported_at":"2026-12-10T10:00:00Z"},"# + you)
        #expect(file.who == "From a file import" && file.how == "QIF · imported by You")
        #expect(
            try created("purser", #""purser":{"kind":"x","label":"Balance true-up"}"#).how
                == "Balance true-up")
    }

    @Test func whatIsNotKnownIsSaid() throws {
        #expect(try history().origin(sampleValues).who == "Not known")
        #expect(try history().noChanges == "No changes since it was created.")
        #expect(try history().retentionNote == nil)
        #expect(try history(incomplete: true).noChanges == "No changes in the last 180 days.")
        #expect(
            try history(incomplete: true).retentionNote
                == "Changes are kept for 180 days. Older ones are not shown.")
    }

    @Test func aChangeSaysWhoAndWhen() throws {
        let steps = try history(
            changes: #"""
                [{"at":"2026-12-11T10:00:00Z","label":"Category","detail":"Dining → Groceries",
                "actor":{"kind":"person","is_you":false,"user":{"name":"Alex","is_you":false}},
                "channel":null,"request_id":null}]
                """#
        ).steps(sampleValues)
        #expect(steps.map(\.label) == ["Category"] && steps[0].detail == "Dining → Groceries")
        #expect(steps[0].by == "Alex" && steps[0].when.contains("2026"))
    }

    @Test func olderChangesGoByTheCursor() {
        #expect(TransactionHistory.request("t1").target == "/transactions/t1/history")
        #expect(
            TransactionHistory.request("t1", after: "c+1").target
                == "/transactions/t1/history?cursor=c%2B1")
    }

    @Test func aChangeLeadsToItsRequestForWhoMayReadTheAuditLog() throws {
        let change = { (request: String) in
            #"[{"at":"2026-12-10T10:00:00Z","label":"Category changed","detail":null,"#
                + #""actor":{"kind":"person","is_you":true},"channel":null,"request_id":\#(request)}]"#
        }
        let named = change(#""req-1""#)
        #expect(
            try history(changes: named, audit: true).steps(sampleValues).map(\.auditRequest)
                == ["req-1"])
        #expect(
            try history(changes: named).steps(sampleValues).map(\.auditRequest) == [nil])
        #expect(
            try history(changes: change("null"), audit: true).steps(sampleValues)
                .map(\.auditRequest) == [nil])
    }
}
