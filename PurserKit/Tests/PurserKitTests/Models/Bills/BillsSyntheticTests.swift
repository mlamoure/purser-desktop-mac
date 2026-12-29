import Testing

@testable import PurserKit

/// The recorded answers read as the models expect: they are the released server's own.
@Suite struct BillsSyntheticTests {
    private let backend = SyntheticBackend(rows: 10)

    private func read<T: Decodable & Sendable>(_ request: APIRequest, as type: T.Type) async throws
        -> T
    {
        try Coding.decoder.decode(type, from: try await backend.send(request).body)
    }

    @Test func everyStatusHasItsSchedules() async throws {
        for status in ScheduleStatus.allCases {
            let found = try await read(status.request, as: [Schedule].self)
            #expect(!found.isEmpty, "\(status)")
            if status != .all {
                #expect(found.allSatisfy { $0.status == status.rawValue }, "\(status)")
            }
        }
    }

    @Test func everyScheduleIsUnderAnAccountAndHasItsOccurrences() async throws {
        let schedules = try await read(ScheduleStatus.all.request, as: [Schedule].self)
        let accounts = try await read(.get("/accounts"), as: [ScheduleForm.Account].self)
        let groups = ScheduleGroup.list(schedules, accounts: accounts)
        #expect(Set(groups.flatMap(\.rows).map(\.schedule.id)) == Set(schedules.map(\.id)))
        for schedule in schedules {
            _ = try await read(.get("/schedules/\(schedule.id)"), as: ScheduleOccurrences.self)
        }
    }

    @Test func theFormIsComparedWithBankTransactions() async throws {
        let answer = try await read(
            .json("POST", "/schedules/match-preview", [:]), as: MatchPreview.self)
        #expect(!answer.rows.isEmpty)
    }
}
