import Foundation
import Testing

@Suite struct TableTextTests {
    private func safe(_ text: String, amount: Bool = false) -> String {
        TableText.safe(.init(text: text, isAmount: amount))
    }

    @Test(arguments: [
        "=1+1", "+1", "-1", "@SUM(A1)", "\t=1", "\r=1", "  =1+1", "\u{A0}@x", "\u{FF1D}1+1",
        "-5 returned",
    ])
    func wordsASpreadsheetWouldRunBecomeText(_ text: String) {
        #expect(safe(text) == "'" + text)
    }

    @Test(arguments: ["Harbor Market", "A = B", "3-2-1 Books", "", " "])
    func ordinaryWordsStayAsTheyAre(_ text: String) { #expect(safe(text) == text) }

    @Test(arguments: [
        "-418.20", "+12.00", "-$418.20", "$-418.20", "-1.234,56 €", "-1\u{202F}234,56 €",
    ])
    func aFigureKeepsItsSign(_ text: String) { #expect(safe(text, amount: true) == text) }

    @Test(arguments: ["-1+cmd", "=1", "-A1", "+", "-1*2", "-(1)", "@1"])
    func aFigureThatCouldCalculateIsWords(_ text: String) {
        #expect(safe(text, amount: true) == "'" + text)
    }

    @Test func aTabInACellStartsNoOtherCell() {
        let text = TableText.tabSeparated([
            [.init(text: "a\tb\nc"), .init(text: "-1.00", isAmount: true)], [.init(text: "d")],
        ])
        #expect(text == "a b c\t-1.00\nd")
    }

    @Test func csvQuotesWhatNeedsIt() {
        let csv = TableText.csv(
            titles: ["Payee", "Amount"],
            [
                [.init(text: "Smith, \"Jo\""), .init(text: "-1.00", isAmount: true)],
                [.init(text: "=a,b"), .init(text: "")], [.init(text: "two\r\nlines")],
            ])
        #expect(
            csv == "\u{FEFF}Payee,Amount\r\n\"Smith, \"\"Jo\"\"\",-1.00\r\n\"'=a,b\",\r\n"
                + "\"two\r\nlines\"\r\n")
    }
}
