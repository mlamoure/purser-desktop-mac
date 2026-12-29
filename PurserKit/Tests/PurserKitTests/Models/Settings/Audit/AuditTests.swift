import Foundation
import Testing

@testable import PurserKit

@MainActor @Suite struct AuditTests {
    private let now = try! Date("2026-12-24T12:00:00Z", strategy: .iso8601)

    private static let recorded = try! Coding.decoder.decode(
        JSONValue.self, from: SyntheticBackend.fixture("SettingsAdministrators/activity")
    ).elements

    private func entry(
        _ isIt: @escaping (JSONValue) -> Bool, with changes: [String: JSONValue] = [:]
    ) throws -> AuditEntry {
        let found = try #require(Self.recorded.first { isIt($0) })
        return try Coding.decoder.decode(
            AuditEntry.self, from: Coding.encoder.encode(found.with(changes)))
    }

    private func line(_ entry: AuditEntry) -> AuditLine {
        AuditLine(entry, accountNames: ["assets.checking": "Checking"], values: testValues)
    }

    private func value(_ name: String, in query: [(String, String)]) -> String? {
        query.first { $0.0 == name }?.1
    }

    // MARK: Asking

    // Linux: audit/model.rs, export_uses_frozen_query_without_page_limits.
    @Test func anExportCoversWhatThePagesDo() {
        var filter = AuditFilter.related(to: "abc")
        #expect(value("since", in: filter.query(asOf: now)) == nil)
        #expect(value("view", in: filter.query(asOf: now)) == "technical")
        filter.dataType = "A&B"
        let page = filter.page(asOf: now, after: "x/+").target
        let export = filter.export(asOf: now, as: .csv).target
        #expect(page.hasSuffix("&limit=50&cursor=x%2F%2B"))
        #expect(
            page.replacing("/activity", with: "/export")
                .replacing("limit=50&cursor=x%2F%2B", with: "format=csv") == export)
        #expect(export.contains("data_type=A%26B") && export.contains("until=2026-12-24T12"))
    }

    // Linux: dates_include_timezone_and_are_ordered.
    @Test func aPeriodHasATimeZoneAndAnOrder() {
        var filter = AuditFilter()
        #expect(value("since", in: filter.query(asOf: now)) == "2026-12-17T12:00:00.000Z")
        let hour = now.addingTimeInterval(3_600)
        #expect(AuditFilter.Period.between(hour, now).problem != nil)
        #expect(AuditFilter.Period.between(now, now).problem == nil)
        // Linux: a_day_filters_from_its_start_to_its_end. Here the unit is a minute.
        filter.period = .between(now.addingTimeInterval(42), hour.addingTimeInterval(17))
        let query = filter.query(asOf: now)
        #expect(value("since", in: query) == "2026-12-24T12:00:00.000Z")
        #expect(value("until", in: query)?.hasPrefix("2026-12-24T13:00:59.99") == true)
    }

    @Test func whatIsOnCanBeTakenAway() {
        var filter = AuditFilter()
        #expect(filter.tokens.isEmpty && !filter.needsEvidence)
        filter.view = .changes
        filter.outcome = "denied"
        filter.privacy = "requested"
        filter.onlyExternal = true
        filter.period = .last(days: 30)
        #expect(filter.tokens == [.period, .outcome, .privacy, .external])
        #expect(
            filter.tokens.map { filter.words($0, nil, testValues) } == [
                "Last 30 days", "Denied", "Privacy used (fields withheld on request)",
                "Included external identifiers",
            ])
        #expect(filter.needsEvidence)
        for token in filter.tokens { filter.remove(token) }
        #expect(filter == filter.reset && filter.view == .changes)
        // One request is looked for in all that is kept, and without it the usual week is back.
        var related = AuditFilter.related(to: "0123456789")
        #expect(related.tokens == [.request])
        #expect(related.words(.request, nil, testValues) == "Related request: 01234567")
        related.remove(.request)
        #expect(related.period == .last(days: 7))
    }

    // MARK: Words

    // Linux: missing_null_and_unchanged_are_distinct.
    @Test func notThereNotSetAndUnchangedAreThreeThings() {
        let changes = AuditChange.list([
            "before": ["same": 1, "old_value": true], "after": ["same": 1, "new": nil],
        ])
        #expect(
            changes == [
                AuditChange(field: "New", before: "Not present", after: "Not set"),
                AuditChange(field: "Old value", before: "Yes", after: "Not present"),
            ])
        #expect(
            AuditChange.list(["before": nil, "after": ["a": ["b": 2]]])[0].after == #"{"b":2}"#)
    }

    @Test func whatHappenedAndToWhat() throws {
        let read = try entry { $0["action"] == "mcp.search_transactions" }
        #expect(line(read).what == "Transactions" && line(read).whoKind == "Integration")
        let change = try entry { $0["action"] == "user.password_reset_issued" }
        #expect(line(change).what == "User · password reset issued")
        #expect(line(change).data.contains("Expires at"))
        #expect(testValues.choice(.auditOutcome, "uncertain") == "Delivery uncertain")
        #expect(AuditWords.subject("agent-requests") == "Agent requests")
    }

    /// A provider can give a member the administrator's name. The address is what tells them apart.
    @Test func twoPeopleOfOneNameAreToldApart() throws {
        let lines = try ["suite.admin@example.com", "sam@example.com"].map { address in
            let entry = try entry(
                { $0["identity"]?["kind"] == "session" },
                with: [
                    "at": "2026-12-24T09:05:00Z",
                    "identity": [
                        "name": .string("session:oidc:\(address)"), "kind": "session",
                        "user_name": "Suite Admin",
                    ],
                ])
            let line = line(entry)
            // First, where a long name cannot push it out of the column.
            #expect(line.who == address && line.person == "Suite Admin")
            #expect(line.spoken.contains(", \(address), Suite Admin, browser session, "))
            let details = AuditDetails(entry, accountNames: [:], values: testValues)
            #expect(
                details.sections.first { $0.title == "Recipient / actor" }?.lines
                    == [address, "Name: Suite Admin", "Browser session"])
            return line
        }
        #expect(lines[0].who != lines[1].who && lines[0].spoken != lines[1].spoken)
    }

    @Test func aSignInGoesByItsAddress() throws {
        let web = try entry {
            $0["identity"]?["name"] == "session:password:suite.admin@example.com"
        }
        #expect(line(web).who == "suite.admin@example.com" && line(web).person == "Suite Admin")
        #expect(line(web).whoKind == "Browser session")
        // Without a name of their own the server gives the address in its place.
        let unnamed = try entry { $0["identity"]?["user_name"] == "sam@example.com" }
        #expect(line(unnamed).who == "sam@example.com" && line(unnamed).person == nil)
        let app = try entry(
            { _ in true },
            with: [
                "identity": [
                    "name": "session:purser-mac:sam@example.com", "kind": "session",
                    "user_name": nil,
                ]
            ])
        #expect(line(app).who == "sam@example.com" && line(app).whoKind == "App session")
    }

    @Test func voiceOverReadsTimeWhoWhatAndOutcome() throws {
        let read = try entry(
            {
                $0["outcome"] == "shared" && $0["privacy"]?["requested"]?.elements.isEmpty == false
                    && $0["channel"] == "rest"
            }, with: ["at": "2026-12-24T09:05:00Z"])
        let spoken = plainSpaces(line(read).spoken)
        #expect(
            spoken.hasPrefix(
                "Dec 24, 2026 at 9:05 AM, Household planner, integration, Transactions, Returned "
                    + "by Purser, Privacy used, 12 items · "), "\(spoken)")
        #expect(spoken.hasSuffix(" · Checking"))
    }

    @Test func theDetailsOfACall() throws {
        let read = try entry {
            $0["privacy"]?["requested"]?.elements.isEmpty == false && $0["channel"] == "rest"
        }
        let details = AuditDetails(
            read, accountNames: ["assets.checking": "Checking"], values: testValues)
        let sections = Dictionary(
            uniqueKeysWithValues: details.sections.map { ($0.title, $0.lines) })
        #expect(
            sections["Recipient / actor"] == ["Household planner · acting for Suite Admin"])
        let authorization = try #require(sections["Authorization at the time"])
        #expect(authorization[0] == "read")
        #expect(authorization[1].hasPrefix("Access granted by Suite Admin on Dec "))
        #expect(sections["Response contents"]?.contains("12 items returned") == true)
        #expect(sections["Coverage"]?.first == "Accounts in response: Checking")
        #expect(sections["Coverage"]?.contains { $0.hasPrefix("Dates in response: Dec ") } == true)
        #expect(
            sections["Privacy"]?.first
                == "Privacy requested: the caller asked to leave out individual amounts, "
                + "descriptions, merchant names.")
        #expect(
            sections["Outcome and evidence"]?.last
                == "HTTP response completion. Downstream receipt or forwarding is not verified.")
        #expect(details.technical[0] == "GET /transactions · rest")
        #expect(details.recorded.contains("\"status\" : 200"))
    }

    @Test func anEntryFromBeforeIdentitiesWereRecorded() throws {
        let old = try entry(
            { _ in true },
            with: [
                "identity": ["name": "Budget Assistant", "kind": "api", "historical": false],
                "sharing": nil, "privacy": nil, "completion_point": nil, "outcome": "legacy",
                "before_after": nil, "kind": "read",
            ])
        let lines = AuditDetails(old, accountNames: [:], values: testValues).sections
            .flatMap(\.lines)
        for expected in [
            "Current credential label; historical identity was not captured.",
            "Historical permissions were not recorded.",
            "Original access grant was not recorded.",
            "Detailed sharing information was not recorded.", "Historical entry",
            "Completion point not recorded. Downstream receipt or forwarding is not verified.",
        ] { #expect(lines.contains(expected), "\(expected)") }
    }

    @Test func everyRecordedEntryCanBeRead() throws {
        for value in Self.recorded {
            let entry = try Coding.decoder.decode(
                AuditEntry.self, from: Coding.encoder.encode(value))
            #expect(!line(entry).what.isEmpty && !line(entry).who.contains("session:"))
            #expect(!AuditDetails(entry, accountNames: [:], values: testValues).sections.isEmpty)
        }
    }

    @Test func whatIsKeptAndWhatWasMissed() throws {
        func options(_ failures: Int) throws -> AuditOptions {
            let recorded = try Coding.decoder.decode(
                JSONValue.self, from: SyntheticBackend.fixture("SettingsAdministrators/options"))
            return try Coding.decoder.decode(
                AuditOptions.self,
                from: Coding.encoder.encode(
                    recorded.with([
                        "retained_since": "2026-12-01T06:00:00Z",
                        "capture_health": [
                            "failures": .number(Decimal(failures)),
                            "since": "2026-12-20T05:01:56.378174+00:00",
                        ],
                    ])))
        }
        #expect(
            plainSpaces(try options(0).retention(testValues))
                == "Retention: 90 days. Earliest retained entry: Dec 1, 2026 at 6:00 AM.")
        #expect(try options(0).captureProblem(testValues) == nil)
        #expect(
            plainSpaces(try options(2).captureProblem(testValues) ?? "").hasPrefix(
                "Audit capture or completion failed 2 times in this server process since Dec 20, "
                    + "2026 at 5:01 AM."))
    }

    // MARK: Reading

    @Test func olderEntriesFollowInOrder() async throws {
        try await withAdministrator { session, sent in
            let model = AuditModel(session: session)
            model.filter.view = .technical
            #expect(sent.requests("GET", "/audit/activity").isEmpty, "nobody looks at it yet")
            model.start()
            await eventually("the first page and the options") {
                model.entries.count == 50 && !model.isReading && model.options != nil
            }
            #expect(model.hasMore && model.status(testValues).hasPrefix("more available · Ret"))
            model.readMore()
            model.readMore()
            await eventually("the second") { !model.isReading && model.entries.count > 50 }
            #expect(sent.requests("GET", "/audit/activity").count == 2, "one read at a time")
            while model.hasMore, model.problem == nil {
                model.readMore()
                await eventually("a page") { !model.isReading }
            }
            #expect(model.status(testValues).hasPrefix("all matching entries loaded"))
            #expect(Set(model.entries.map(\.id)).count == model.entries.count)
            #expect(model.entries.map(\.at) == model.entries.map(\.at).sorted(by: >))
            let ends = sent.requests("GET", "/audit/activity").map { $0["until"] }
            #expect(Set(ends).count == 1, "every page ends where the first did")
        }
    }

    @Test func aFilterReadsAgainAndAFailureHidesTheOldEntries() async throws {
        let failing: SyntheticBackend.Handler = { request in
            guard request["outcome"] != "denied" else {
                throw SyntheticRefusal(status: 500, sentence: "")
            }
            return try SyntheticAdministration().activity(request)
        }
        try await withAdministrator(answers: ["/audit/activity": failing]) { session, sent in
            let model = AuditModel(session: session)
            model.start()
            await eventually("read") { model.isRead }
            #expect(!model.entries.isEmpty)
            model.filter.outcome = "empty"
            await eventually("filtered") { model.entries.count == 1 }
            let entry = try #require(model.entries.first)
            #expect(line(entry).outcome == "No matching records")
            model.filter.outcome = "denied"
            await eventually("failed") { model.problem != nil }
            #expect(model.entries.isEmpty && !model.hasMore)
            model.filter = .related(to: try #require(entry.request))
            await eventually("related") { model.problem == nil && model.entries.count == 1 }
            #expect(sent.requests("GET", "/audit/activity").last?["since"] == nil)
        }
    }

    @Test func withoutItsChoicesTheLogStillReads() async throws {
        let failing: SyntheticBackend.Handler = { _ in
            throw SyntheticRefusal(status: 500, sentence: "")
        }
        try await withAdministrator(answers: ["/audit/options": failing]) { session, _ in
            let model = AuditModel(session: session)
            model.start()
            await eventually("read") { model.isRead && model.optionsProblem != nil }
            #expect(!model.entries.isEmpty && model.problem == nil)
        }
    }

    // Linux: export.rs, exported_files_are_private_and_do_not_replace.
    @Test func anExportIsTheServersFileUnchanged() async throws {
        let file = Data([0xEF, 0xBB, 0xBF] + Array("a,b\r\n\"é\",=1\r\n".utf8))
        let answer: SyntheticBackend.Handler = { _ in
            APIAnswer(status: 200, body: file, contentType: "text/csv")
        }
        try await withAdministrator(answers: ["/audit/export": answer]) { session, sent in
            let model = AuditModel(session: session)
            model.start()
            await eventually("read") { model.isRead }
            let data = try await model.export(as: .csv)
            #expect(data == file && !model.isExporting)
            let export = try #require(sent.requests("GET", "/audit/export").first)
            #expect(export["format"] == "csv" && export["limit"] == nil)
            #expect(export["until"] == sent.requests("GET", "/audit/activity").last?["until"])
            let url = FileManager.default.temporaryDirectory
                .appending(path: "\(UUID().uuidString).csv")
            defer { try? FileManager.default.removeItem(at: url) }
            try AuditModel.write(data, to: url)
            #expect(try Data(contentsOf: url) == file)  // local file
            let mode =
                try FileManager.default.attributesOfItem(
                    atPath: url.path(percentEncoded: false))[.posixPermissions] as? Int
            #expect(mode == 0o600)
        }
    }

    /// The file would be left to whoever is at the Mac then.
    @Test func anExportThatArrivesAfterSigningOutIsDropped() async throws {
        let signedOut = DispatchSemaphore(value: 0)
        let answer: SyntheticBackend.Handler = { _ in
            _ = signedOut.wait(timeout: .now() + 10)
            return APIAnswer(status: 200, body: Data("a,b".utf8), contentType: "text/csv")
        }
        try await withAdministrator(answers: ["/audit/export": answer]) { session, sent in
            let model = AuditModel(session: session)
            let export = Task { try await model.export(as: .csv) }
            await eventually("asked") { !sent.requests("GET", "/audit/export").isEmpty }
            session.end()
            signedOut.signal()
            await #expect(throws: CancellationError.self) { _ = try await export.value }
        }
    }

    @Test func aRefusedExportSaysWhy() async throws {
        let answer: SyntheticBackend.Handler = { _ in
            throw SyntheticRefusal(status: 403, sentence: "requires scope: admin")
        }
        try await withAdministrator(answers: ["/audit/export": answer]) { session, _ in
            let model = AuditModel(session: session)
            await #expect(throws: PurserError.self) { _ = try await model.export(as: .json) }
            #expect(!model.isExporting)
        }
    }
}
