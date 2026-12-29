import Foundation
import Testing

@testable import PurserKit

private func refusal(_ status: Int, _ body: String, retryAfter: Int? = nil) -> PurserError? {
    PurserError(APIAnswer(status: status, body: Data(body.utf8), retryAfter: retryAfter))
}

// The shapes are those of the Linux client's kit/notice.rs. Its sentences belong to the forms kit.
@Suite struct PurserErrorTests {
    @Test func aDetailIsTheMessage() {
        #expect(
            refusal(422, #"{"detail":"amount must not be zero"}"#)
                == .refused(
                    status: 422, code: nil, message: "amount must not be zero", retryAfter: nil))
    }

    @Test func fieldProblemsAreJoined() {
        let body = #"{"detail":[{"loc":["body",1],"msg":"Field required"},{"msg":"Not a date"}]}"#
        #expect(
            refusal(422, body)
                == .refused(
                    status: 422, code: nil, message: "Field required; Not a date", retryAfter: nil))
    }

    @Test(arguments: [
        #"{"detail":{"code":"more_than_held","message":"the lots hold 10 shares","item":2}}"#,
        #"{"code":"more_than_held","message":"the lots hold 10 shares"}"#,
    ])
    func aCodedRefusalKeepsItsCode(_ body: String) {
        #expect(
            refusal(422, body)
                == .refused(
                    status: 422, code: "more_than_held", message: "the lots hold 10 shares",
                    retryAfter: nil))
    }

    @Test(arguments: [
        ("", ""), ("<html>502 Bad Gateway</html>", ""), ("upstream is down", "upstream is down"),
        ("{}", ""), ("null", ""), (#"{"detail":7}"#, ""),
    ])
    func anAnswerWithoutADetail(_ body: String, _ message: String) {
        #expect(
            refusal(502, body)
                == .refused(status: 502, code: nil, message: message, retryAfter: nil))
    }

    /// `purser/api/expected.py`: what became of a row that is no longer open.
    @Test func aConflictKeepsItsResolution() {
        let body = #"""
            {"detail":{"code":"expected_settled","message":"it was skipped",
            "resolution":{"kind":"skipped","transaction_id":null}}}
            """#
        #expect(
            refusal(409, body)
                == .refused(
                    status: 409, code: "expected_settled", message: "it was skipped",
                    retryAfter: nil,
                    resolution: ["kind": "skipped", "transaction_id": .null]))
    }

    @Test func aCodeWithoutWords() {
        #expect(
            refusal(409, #"{"detail":{"code":"busy"}}"#)
                == .refused(status: 409, code: "busy", message: "", retryAfter: nil))
    }

    @Test func keepsRetryAfter() {
        #expect(
            refusal(429, #"{"detail":"too many attempts"}"#, retryAfter: 30)
                == .refused(
                    status: 429, code: nil, message: "too many attempts", retryAfter: 30))
    }

    @Test func anUnacceptedSignInIsSignedOut() {
        #expect(refusal(401, #"{"detail":"not signed in"}"#) == .signedOut("not signed in"))
    }

    @Test func aSuccessIsNoRefusal() {
        #expect(refusal(200, "[]") == nil)
        #expect(refusal(204, "") == nil)
    }

    @Test func anUnreadableAnswerSaysWhereAndNotWhat() {
        let answer = APIAnswer(status: 200, body: Data(#"[{"amount":"secret"}]"#.utf8))
        #expect(throws: PurserError.unreadable("answer.0.amount: not valid")) {
            try answer.decode([[String: Money]].self)
        }
        #expect(throws: PurserError.unreadable("answer: not valid")) {
            try APIAnswer(status: 200, body: Data("<html>".utf8)).decode([String].self)
        }
    }
}
