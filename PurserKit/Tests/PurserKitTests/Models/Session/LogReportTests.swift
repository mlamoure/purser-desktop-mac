import Foundation
import OSLog
import Testing

@testable import PurserKit

/// The Linux client's tests of `release/src/logs.rs`. Every credential here is made up.
@Suite struct LogReportTests {
    @Test(arguments: [
        ("Authorization: Bearer abc.def-123 sent", "Authorization: Bearer [masked] sent"),
        ("GET /callback?code=xyz&state=1", "GET /callback?code=[masked]&state=1"),
        (
            #"{"access_token":"aaa","refresh_token": "bbb"}"#,
            #"{"access_token":"[masked]","refresh_token": "[masked]"}"#
        ),
        ("code_verifier=v1 code=2", "code_verifier=[masked] code=[masked]"),
        ("postcode=12345", "postcode=12345"),
        ("the code was refused", "the code was refused"),
        ("got purser_rt_synthetic.token-1 back", "got [masked] back"),
        ("paid -12.34 to them", "paid [masked] to them"),
        ("paid $1,234.56.", "paid [masked]."),
        ("was 12.340000, is −1.234,50 €", "was [masked], is [masked] €"),
        ("closed (1006) after 3.5 s", "closed (1006) after 3.5 s"),
        ("version 2026.12.10 on 27.3.1", "version 2026.12.10 on 27.3.1"),
    ])
    func credentialsAreMasked(line: String, masked: String) {
        #expect(LogReport.mask(line) == masked)
    }

    @Test func theHeaderNamesVersionsOnly() {
        let text = LogReport.text(
            app: "2026.12.8", server: nil, system: "Version 27.3", lines: [])
        #expect(
            text == """
                Purser for Mac 2026.12.8
                Server: not connected
                macOS: Version 27.3

                (no logs yet)

                """)
    }

    @Test func theNewestLinesFit() {
        let text = LogReport.text(
            app: "1", server: "1", system: "1", lines: ["first", "second", "third code=9"],
            limit: 20)
        #expect(text.hasSuffix("\n(older lines left out)\nsecond\nthird code=[masked]\n"))
    }

    /// Everything a careless line could hold, logged as the app logs, and then copied.
    @Test func whatAPersonOwnsIsNotInTheCopiedText() async throws {
        let payee = "Fourth Coffee"
        let amounts = ["-1234.56", "87.65"]
        let tokens = ["purser_xt_synthetic-one", "purser_at_synthetic-two", "synthetic-bearer-3"]
        let last = "last line \(UUID().uuidString)"
        // Of its own: other tests look for a secret in the log of this same process.
        let subsystem = "PurserKitTests.LogReport"
        let log = Logger(subsystem: subsystem, category: "live")
        log.notice("saved \(payee) \(amounts[0]) with \(tokens[0])")
        log.error("sum \(87.65) of 3 rows")
        // Said to be public by mistake: only a payee cannot be told from other words.
        log.notice("saved \(amounts[0], privacy: .public), \(amounts[1], privacy: .public)")
        log.notice("sent \(tokens[1], privacy: .public), Bearer \(tokens[2], privacy: .public)")
        log.notice("\(last, privacy: .public)")
        // The log can be read a moment late.
        for _ in 0..<4 {
            let text = await LogReport.collect(
                serverVersion: "2026.12.9", subsystem: subsystem)
            guard text.contains(last) else {
                try await Task.sleep(for: .seconds(1))
                continue
            }
            #expect(text.contains("sum [masked] of 3 rows"))
            for word in [payee, "1234.56", "87.65"] + tokens {
                #expect(!text.contains(word), "\(word)")
            }
            return
        }
        withKnownIssue { Issue.record("macOS did not hand out its log, so it was not checked") }
    }

    /// The one way a payee could get in: a text that the code says is public. Each place that does
    /// is listed here once somebody has looked at what it can hold.
    @Test func onlyReviewedLinesArePublic() throws {
        var found: [String] = []
        for file in try SourceFiles.all() {
            let text = try String(contentsOf: file, encoding: .utf8)  // local file
            found += text.split(separator: "\n").filter { $0.contains("privacy: .public") }
                .map { "\(file.lastPathComponent): \($0.trimmingCharacters(in: .whitespaces))" }
        }
        #expect(
            Set(found) == [
                // The code of an error frame, a word of the server's own.
                #"LiveDriver.swift: Log.live.notice("The live socket reported \(code, privacy: .public).")"#,
                // "read" or "stored", written in the code.
                #"ServerConnection.swift: "The sign-in could not be \(what, privacy: .public) in the Keychain (\(status)).")"#,
            ])
    }

    @Test func aLogThatNeverComesIsSaid() async {
        let lines = await LogReport.newest(within: .milliseconds(50)) {
            Thread.sleep(forTimeInterval: 5)
            return ["too late"]
        }
        #expect(lines == ["The log could not be read: macOS did not answer."])
    }
}
