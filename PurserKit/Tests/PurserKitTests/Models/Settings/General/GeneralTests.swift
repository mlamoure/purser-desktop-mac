import Foundation
import Testing

@testable import PurserKit

@Suite struct GeneralWordsTests {
    @Test func daysAreWholeAndInRange() {
        #expect(DaysSetting.attention.days(" 30 ") == 30)
        #expect(DaysSetting.attention.days("0") == nil)
        #expect(
            DaysSetting.attention.problem == "Enter a whole number of days from 1 to 3650.")
        #expect(DaysSetting.entryMatch.days("2.5") == nil)
        #expect(DaysSetting.entryMatch.days("0") == 0)
        for text in ["29", "366", "60.5", "", "-60", "٦٠", "99999999999999999999"] {
            #expect(DaysSetting.schedules.days(text) == nil, "\(text)")
        }
        #expect(DaysSetting.schedules.days("365") == 365)
        #expect(
            DaysSetting.schedules.problem == "Enter a whole number of days from 30 to 365.")
    }

    @Test func aWindowInWords() {
        #expect(GeneralWords.transferWindow(0) == "same day")
        #expect(GeneralWords.transferWindow(1) == "up to 1 day apart")
        #expect(GeneralWords.transferWindow(5) == "up to 5 days apart")
    }

    @Test func zonesLeadWithUTCAndKeepAnUnknownCurrentZone() {
        let zones = TimeZoneChoices.list(current: "Etc/Example")
        #expect(zones.first == "UTC" && zones.contains("Etc/Example"))
        #expect(Set(zones).count == zones.count)
        #expect(TimeZoneChoices.meant(" europe/paris ", current: "UTC") == "Europe/Paris")
        #expect(TimeZoneChoices.meant("Mars/Olympus", current: "UTC") == "Mars/Olympus")
    }

    @Test func thePasswordFormSaysWhyItCannotSave() {
        func hint(_ current: String, _ new: String, _ again: String) -> String? {
            PasswordWords.hint(current: current, new: new, again: again)
        }
        #expect(hint("", "longenough", "longenough") == "Enter your current password.")
        #expect(
            hint("old", "short", "short") == "The new password needs at least 8 characters.")
        #expect(
            hint("old", "longenough", "longenougH") == "The two new passwords are not the same.")
        #expect(hint("old", "longenough", "longenough") == nil)
        #expect(
            PasswordWords.changed(others: 2)
                == "Password changed. 2 other sign-ins were signed out.")
        #expect(PasswordWords.changed(others: 0) == "Password changed.")
    }

    @Test func rejectedCredentialsAreNeverEchoed() {
        for status in [400, 403, 409, 422, 429, 500] {
            for code in [nil, "some_code"] {
                let error = PurserError.refused(
                    status: status, code: code, message: "private input", retryAfter: nil)
                for problem in [
                    SettingsProblem.password(error),
                    SettingsProblem.write(error, hiding: ["", "private input"]),
                ] {
                    let words = ErrorWords(problem)
                    #expect(!words.sentence.contains("private input"))
                    #expect(words.details == nil)
                }
            }
        }
        let old = PurserError.refused(
            status: 403, code: "browser_sign_in_required", message: "", retryAfter: nil)
        #expect(SettingsProblem.password(old).sentence == ErrorWords(old).sentence)
        let useful = PurserError.refused(
            status: 422, code: nil, message: "filters.text must be a list", retryAfter: nil)
        #expect(
            SettingsProblem.write(useful, hiding: ["secret"]).sentence
                == "Filters.text must be a list.")
    }

    @Test func howPurserIsReachedIsSaidWithoutGuessing() throws {
        let recorded = try Coding.decoder.decode(
            JSONValue.self, from: SyntheticBackend.fixture("Settings/network"))
        func reach(_ changes: [String: JSONValue]) throws -> NetworkReach {
            try Coding.decoder.decode(
                NetworkReach.self, from: Coding.encoder.encode(recorded.with(changes)))
        }
        #expect(try reach([:]).mode.hasPrefix("Reachable from: not reported."))
        let home = try reach(["reach": "home_network", "public_url_is_local": true])
        #expect(home.notes.first?.contains("plain HTTP") == true)
        #expect(home.warnings.first?.hasPrefix("PURSER_PUBLIC_URL still says") == true)
        let proxy = try reach([
            "reach": "reverse_proxy", "port_reach": "home_network", "bind_address": "0.0.0.0",
            "forwarded_trusts_everyone": true, "forwarded_allow_ips": "*",
        ])
        #expect(proxy.agentWarnings.isEmpty && proxy.warnings.count == 2)
        #expect(try reach(["guide_url": "file:///etc/hosts"]).guide == nil)
        // The documentation is where agents connect.
        let at = try reach(["mcp_url": "https://purser.example.com/books/mcp"])
        #expect(
            at.documents.map(\.address.absoluteString) == [
                "https://purser.example.com/books/docs", "https://purser.example.com/books/redoc",
                "https://purser.example.com/books/llms.txt",
            ])
        for address in [
            "file:///Applications/mcp", "purser://connect/mcp", "/mcp", "//b.example.com/mcp",
        ] {
            #expect(try reach(["mcp_url": .string(address)]).documents.isEmpty, "\(address)")
        }
    }
}

@MainActor @Suite struct ServerSettingsTests {
    @Test func aChangeIsSentAloneAndTheAppFollows() async throws {
        try await withSettings { app in
            let model = ServerSettingsModel(session: app.session)
            model.start()
            await eventually("reads them") { model.settings != nil && model.network != nil }
            #expect(model.settings?.scheduleDays == 60)
            try await model.apply(.timeZone("Asia/Tokyo"))
            #expect(model.settings?.timeZone == "Asia/Tokyo")
            await eventually("the app's clock follows") {
                app.session.values.timeZone.identifier == "Asia/Tokyo"
            }
            try await model.apply(.grafanaURL("https://grafana.example.com"))
            try await model.apply(.grafanaURL(nil))
            #expect(model.settings?.grafanaURL == nil)
            #expect(
                app.server.with(\.writes).map(\.body) == [
                    .json(["timezone": "Asia/Tokyo"]),
                    .json(["grafana_url": "https://grafana.example.com"]),
                    .json(["grafana_url": .null]),
                ])
        }
    }

    @Test func aRefusedValueChangesNothingAndSaysWhy() async throws {
        try await withSettings { app in
            let model = ServerSettingsModel(session: app.session)
            model.start()
            await eventually("reads them") { model.settings != nil }
            let before = model.settings
            await #expect(
                throws: SettingsProblem(
                    "Must be an IANA time zone name, e.g. America/New_York or UTC.")
            ) { try await model.apply(.timeZone("Mars/Olympus")) }
            #expect(model.settings == before)
        }
    }

    @Test func anOlderServerHasNoScheduleSetting() throws {
        let recorded = try Coding.decoder.decode(
            JSONValue.self, from: SyntheticBackend.fixture("Settings/config"))
        guard case .object(var values)? = recorded["values"] else { return }
        values["schedule_materialize_days"] = nil
        let old = try Coding.decoder.decode(
            ServerSettings.self,
            from: Coding.encoder.encode(recorded.with(["values": .object(values)])))
        #expect(DaysSetting.schedules.value(in: old) == nil)
        #expect(DaysSetting.attention.value(in: old) == 90)
    }

    @Test func thePasswordGoesOnceAndIsNotRepeated() async throws {
        try await withSettings { app in
            let account = YourAccount(session: app.session)
            account.start()
            await eventually("reads it") { account.hasPassword == true }
            await #expect(throws: SettingsProblem("Check your current password.")) {
                try await account.changePassword(from: "wrong-one", to: "a-new-password")
            }
            let others = try await account.changePassword(
                from: "suite-only-password-0001", to: "a-new-password")
            #expect(others == 2)
        }
    }
}
