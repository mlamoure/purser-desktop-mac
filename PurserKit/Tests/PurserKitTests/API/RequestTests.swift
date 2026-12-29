import Foundation
import Testing

@testable import PurserKit

@Suite struct RequestTests {
    @Test func escapesTheTarget() {
        #expect(APIRequest.get("/accounts").target == "/accounts")
        let search = APIRequest.get("/transactions", query: [("q", "a+b & c=d/é"), ("limit", "5")])
        #expect(search.target == "/transactions?q=a%2Bb%20%26%20c%3Dd%2F%C3%A9&limit=5")
        #expect(APIRequest.get("/payees/Corner Shop").target == "/payees/Corner%20Shop")
        #expect(APIRequest.get("/payees/A%2FB").target == "/payees/A%2FB")
    }

    @Test func clearingAFieldIsNotLeavingItAlone() throws {
        let body = try #require(
            try APIRequest.json("PATCH", "/x", ["memo": nil, "amount": "1.10"]).encodedBody())
        #expect(String(decoding: body.data, as: UTF8.self) == #"{"amount":"1.10","memo":null}"#)
        #expect(body.contentType == "application/json")
        #expect(try APIRequest.get("/x").encodedBody() == nil)
    }

    @Test func jsonKeepsNumbersExact() throws {
        let text = #"{"a":[1,-2.5,0.1,12345678901234567890.1234],"b":{"c":true,"d":null},"e":""}"#
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        #expect(value["b"] == ["c": true, "d": nil])
        #expect(value["missing"] == nil)
        #expect(String(decoding: try Coding.encoder.encode(value), as: UTF8.self) == text)
    }

    @Test(arguments: [
        ("2026-12-13T08:30:00Z", 0.0), ("2026-12-13T08:30:00.250Z", 0.25),
        ("2026-12-13T08:30:00.250000Z", 0.25), ("2026-12-13T08:30:00.250000+00:00", 0.25),
        ("2026-12-13T09:30:00+01:00", 0.0),
    ])
    func timestampsHaveFractionsOrNot(_ text: String, _ fraction: Double) throws {
        let date = try Timestamps().decode(text)
        #expect(abs(date.timeIntervalSince1970 - (1_797_150_600 + fraction)) < 0.001)
        #expect(try Timestamps().decode(Timestamps().encode(date)) == date)
        let answer = APIAnswer(status: 200, body: Data(#"["\#(text)"]"#.utf8))
        #expect(try answer.decode([Date].self) == [date])
    }

    @Test func aDayIsNotATimestamp() {
        #expect(throws: DecodingError.self) { try Timestamps().decode("2026-12-13") }
    }
}
