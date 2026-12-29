import Foundation
import Testing

@testable import PurserKit

@Suite struct ErrorWordsTests {
    private func refusal(_ status: Int, _ body: String) throws -> ErrorWords {
        ErrorWords(try #require(PurserError(APIAnswer(status: status, body: Data(body.utf8)))))
    }

    @Test(arguments: [
        (422, #"{"detail":"amount must not be zero"}"#, "Amount must not be zero."),
        (
            422, #"{"detail":[{"msg":"Field required"},{"msg":"Not a date"}]}"#,
            "Field required; Not a date."
        ),
        (
            422, #"{"detail":{"code":"more_than_held","message":"the lots hold 10 shares"}}"#,
            "The lots hold 10 shares."
        ),
        (404, #"{"detail":"schedule not found"}"#, "Schedule not found."),
        (
            404, #"{"detail":"Not Found"}"#,
            "This server does not offer this. It may run an older Purser release."
        ),
        (
            403, #"{"detail":"requires scope: admin"}"#,
            "Your account does not have permission for this. Ask an administrator."
        ),
        (
            409, #"{"detail":{"code":"busy"}}"#,
            "Something changed in the meantime. Reload and try again."
        ),
        (
            502, "<html>502 Bad Gateway</html>",
            "The server could not answer just now. Try again in a moment."
        ),
        (400, "", "The server refused this request."),
    ])
    func aRefusal(_ status: Int, _ body: String, _ sentence: String) throws {
        let words = try refusal(status, body)
        #expect(words.sentence == sentence)
        #expect(words.details?.contains("\(status)") == true)
        #expect(!words.signInAgain)
    }

    @Test func signingInAgainIsOfferedWhereItHelps() throws {
        let old = try refusal(
            403, #"{"detail":{"code":"browser_sign_in_required","message":"Use the web app."}}"#)
        #expect(old.signInAgain && old.details == nil && old.sentence.contains("choose Allow"))
        #expect(ErrorWords(PurserError.signedOut("")).signInAgain)
    }

    @Test func noAnswer() {
        let words = ErrorWords(PurserError.unreachable("connection refused"))
        #expect(words.sentence.hasPrefix("Purser could not reach your server."))
        #expect(words.details == "connection refused")
        #expect(ErrorWords(PurserError.localNetworkDenied).sentence.contains("Local Network"))
    }

    @Test func otherErrors() {
        struct Own: LocalizedError { var errorDescription: String? { "the file is empty" } }
        struct Unnamed: Error {}
        #expect(ErrorWords(Own()).sentence == "The file is empty.")
        #expect(ErrorWords(Unnamed()).sentence == "Something went wrong. Try again.")
        #expect(ErrorWords(Unnamed()).details != nil)
    }
}
