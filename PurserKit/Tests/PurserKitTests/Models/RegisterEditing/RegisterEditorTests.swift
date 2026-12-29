import Foundation
import Synchronization
import Testing

@testable import PurserKit

/// The editor over the synthetic household: which call each change makes, and that it makes it
/// once.
@MainActor @Suite(.serialized) struct RegisterEditorTests {
    /// Every write that reached the server.
    private final class Writes: Sendable {
        private let all = Mutex<[APIRequest]>([])
        func add(_ request: APIRequest) { all.withLock { $0.append(request) } }
        var calls: [String] { all.withLock { $0 }.map { "\($0.method) \($0.path)" } }
        func sent(to path: String) -> JSONValue? {
            all.withLock { $0.last { $0.path == path } }?.sent
        }
        var last: JSONValue { all.withLock { $0.last }?.sent ?? .null }
    }

    private let backend = SyntheticBackend(rows: 60)
    private let writes = Writes()
    private let session: AppSession
    private let page: AccountPageModel

    init() async throws {
        session = AppSession(household: backend)
        session.start()
        let session = session
        await eventually("the session") { session.today != nil && !session.accounts.isEmpty }
        let id = try #require(session.accounts.first { $0.connection != nil }?.id)
        page = try #require(AccountPageModel(account: id, session: session))
        let page = page
        page.start()
        await eventually("the page") { page.context != nil && page.today != nil }
        serverHas("posted")
    }

    /// What the row of the tests is on the server when it is about to be changed.
    private func serverHas(_ status: String, id: String = "t1") {
        read(
            "/transactions/{id}",
            ["id": .string(id), "date": "2026-12-10", "status": .string(status)])
    }

    private var editor: RegisterEditor { page.editor }

    /// Answers a write, and notes it. A read of the path goes where it went.
    private func answer(_ path: String, _ value: JSONValue = [:], status: Int = 200) {
        let before = backend.handler(of: path)
        backend.answer(path) { [writes] request in
            if request.method == "GET" {
                guard let before else { throw SyntheticRefusal.unanswered(request) }
                return try before(request)
            }
            writes.add(request)
            return APIAnswer(status: status, body: try Coding.encoder.encode(value))
        }
    }

    private func read(_ path: String, _ value: JSONValue) {
        backend.answer(path) { _ in try .synthetic(value) }
    }

    private static let preview: JSONValue = [
        "preview_token": "token-1", "remove_matches": [], "affected": [],
        "deltas": [["account": "assets.checking", "amount": "-1.0000", "currency": "USD"]],
    ]

    // MARK: Editing

    @Test func aManualRowIsSavedAtOnceWithWhatChanged() async throws {
        serverHas("pending")
        answer("/transactions/{id}")
        let editing = RowEditing(
            try sampleRow([
                "status": "pending", "origin": "human", "waiting_for_bank": true,
            ]), editor: editor)
        #expect(editing.editsFields && editing.editsAmount)
        guard case .done = try await editing.save() else {
            throw Unexpected(description: "not saved")
        }
        #expect(writes.calls.isEmpty)
        editing.fields.payee = "Fourth Coffee"
        _ = try await editing.save()
        #expect(writes.calls == ["PATCH /transactions/t1"])
        #expect(writes.last == ["payee": "Fourth Coffee"])
        // What is saved is not sent again.
        _ = try await editing.save()
        #expect(writes.calls.count == 1)
    }

    @Test func twoSavesAtOnceSendOneRequest() async throws {
        answer("/transactions/{id}/restore")
        let row = try sampleRow(["void": ["amount": "-4.5000"]])
        async let first: Void = editor.restore(row)
        async let second: Void = editor.restore(row)
        try? await first
        try? await second
        #expect(writes.calls == ["POST /transactions/t1/restore"])
    }

    @Test func aPostedRowsMemoAndCategoryNeedNoReview() async throws {
        answer("/transactions/{id}")
        answer("/transactions/{id}/memo")
        let editing = RowEditing(try sampleRow(), editor: editor)
        editing.fields.memo = "Beans"
        editing.fields.category = "expenses.taxes"
        guard case .done = try await editing.save() else {
            throw Unexpected(description: "not saved")
        }
        #expect(writes.calls == ["PUT /transactions/t1/memo", "PATCH /transactions/t1"])
        #expect(writes.last["category"] == "expenses.taxes")
        #expect(writes.last["account"] == .string(page.account?.path ?? ""))
    }

    @Test func aPostedRowsAmountIsReviewedAndAppliedOnce() async throws {
        answer("/transactions/{id}/edit-preview", Self.preview)
        answer(
            "/transactions/{id}/edit-apply", ["edit_id": "e1", "transaction_id": "t9"])
        answer("/transactions/{id}/memo")
        let editing = RowEditing(try sampleRow(), editor: editor)
        editing.fields.amount = Money("-5.50")
        editing.fields.memo = "Beans"
        guard case .review(let review) = try await editing.save() else {
            throw Unexpected(description: "no review")
        }
        #expect(writes.calls == ["POST /transactions/t1/edit-preview"])
        #expect(review.action == "Save Edit" && review.changes.first?.amount == "-$1.00")
        let done = try await editor.apply(review)
        #expect(
            writes.calls.suffix(2) == [
                "POST /transactions/t1/edit-apply", "PUT /transactions/t9/memo",
            ])
        #expect(writes.last == ["memo": "Beans"])
        // The edit is taken back by its own id, on the server.
        answer("/transactions/edits/{id}/undo")
        #expect(done.words == "Transaction edit saved." && done.undo?.title == "Undo Edit")
        try await done.undo?()
        #expect(writes.calls.last == "POST /transactions/edits/e1/undo")
    }

    /// A posted row is replaced by its corrected copy: the way back is a change of that one.
    @Test func aPostedRowsOldCategoryIsOfferedAgain() async throws {
        answer("/transactions/{id}", ["id": "t9"])
        let row = try sampleRow()
        guard case .done(_, let change?) = try await editor.setCategory(row, "expenses.taxes")
        else { throw Unexpected(description: "nothing to undo") }
        #expect(change.words.hasSuffix(" · Changed from Dining"), "\(change.words)")
        #expect(change.undo?.title == "Undo" && change.undo?.spoken == "Undo: back to Dining")
        #expect(change.help == EditNotice.correctedHelp)
        try await change.undo?()
        #expect(writes.calls.last == "PATCH /transactions/t9")
        #expect(writes.last["category"] == .string(row.categoryValue))
        // The same category again changes nothing, and a row that is not posted has no copy.
        guard case .done(_, nil) = try await editor.setCategory(row, row.categoryValue)
        else { throw Unexpected(description: "nothing changed") }
        serverHas("pending")
        let pending = try sampleRow(["status": "pending"])
        guard case .done(_, nil) = try await editor.setCategory(pending, "expenses.taxes")
        else { throw Unexpected(description: "it was not posted") }
    }

    @Test func theReviewedEditCarriesItsTokenAndOneKey() async throws {
        answer(
            "/transactions/{id}/edit-preview",
            Self.preview.with([
                "remove_matches": [
                    ["id": "m1", "kind": "transfer_match", "transaction_ids": ["t1", "t2"]]
                ],
                "affected": [
                    [
                        "transaction_id": "t1", "date": "2026-12-10", "payee": "Contoso",
                        "description": nil, "postings": [],
                    ]
                ],
            ]))
        answer("/transactions/{id}/edit-apply", ["detail": "Try again."], status: 503)
        let editing = RowEditing(try sampleRow(), editor: editor)
        editing.fields.date = LedgerDay("2026-12-09")!
        guard case .review(let review) = try await editing.save() else {
            throw Unexpected(description: "no review")
        }
        #expect(review.action == "Remove Match and Save Edit")
        #expect(review.removals.first?.title == "Transfer match")
        #expect(
            review.removals.first?.entries.map(\.title) == [
                "Dec 10 · Contoso", "Another transaction",
            ])
        var keys: [JSONValue?] = []
        for _ in 0..<2 {
            await #expect(throws: PurserError.self) { try await editor.apply(review) }
            keys.append(writes.last["retry_key"])
        }
        #expect(keys[0] == keys[1] && keys[0]?.stringValue?.count == 36)
        #expect(writes.last["preview_token"] == "token-1")
        #expect(writes.last["remove_matches"] == true && writes.last["date"] == "2026-12-09")
    }

    @Test func aRowThatChangedMeanwhileIsNotSaved() async throws {
        answer(
            "/transactions/{id}/edit-preview", ["detail": "This row changed."], status: 409)
        let editing = RowEditing(try sampleRow(), editor: editor)
        editing.fields.payee = "Fourth Coffee"
        await #expect(throws: StaleEdit.self) { _ = try await editing.save() }
        #expect(editing.fields.payee == "Fourth Coffee")
    }

    @Test func aFailedMemoDoesNotHideThatTheEditWasSaved() async throws {
        answer("/transactions/{id}/edit-preview", Self.preview)
        answer(
            "/transactions/{id}/edit-apply", ["edit_id": "e1", "transaction_id": "t9"])
        answer("/transactions/{id}/memo", ["detail": "The memo is too long."], status: 422)
        let editing = RowEditing(try sampleRow(), editor: editor)
        editing.fields.amount = Money("-5.50")
        editing.fields.memo = "Beans"
        guard case .review(let review) = try await editing.save() else {
            throw Unexpected(description: "no review")
        }
        await #expect {
            try await editor.apply(review)
        } throws: {
            $0.localizedDescription
                == "The edit was saved, but the memo was not. The memo is too long."
        }
    }

    /// The memo that failed is all that a second save sends.
    @Test func aCorrectionIsNotRecordedAgainForItsMemo() async throws {
        answer("/transactions/{id}/edit-preview", Self.preview)
        answer(
            "/transactions/{id}/edit-apply", ["edit_id": "e1", "transaction_id": "t1"])
        answer("/transactions/{id}/memo", ["detail": "Try again."], status: 503)
        let editing = RowEditing(try sampleRow(), editor: editor)
        editing.fields.amount = Money("-5.50")
        editing.fields.category = "expenses.taxes"
        editing.fields.memo = "Beans"
        guard case .review(let review) = try await editing.save() else {
            throw Unexpected(description: "no review")
        }
        await #expect(throws: MemoNotSaved.self) { try await editing.apply(review) }
        answer("/transactions/{id}/memo")
        guard case .done = try await editing.save() else {
            throw Unexpected(description: "the correction was made again")
        }
        #expect(
            writes.calls == [
                "POST /transactions/t1/edit-preview", "POST /transactions/t1/edit-apply",
                "PUT /transactions/t1/memo", "PUT /transactions/t1/memo",
            ])
        _ = try await editing.save()
        #expect(writes.calls.count == 4)
    }

    // MARK: A row that is another one by now

    /// The bank's row matched it while its fields were open, and answers to its id.
    @Test(arguments: [("posted", "t1"), ("posted", "b7"), ("pending", "b7"), ("void", "t1")])
    func aRowThatIsAnotherByNowIsNotChanged(status: String, id: String) async throws {
        serverHas(status, id: id)
        answer("/transactions/{id}")
        answer("/transactions/{id}/split")
        answer("/transactions/{id}/void")
        let row = try sampleRow([
            "status": "pending", "origin": "human", "waiting_for_bank": true,
        ])
        for change: (inout RowFields) -> Void in [
            { $0.amount = Money("-5.50") }, { $0.category = "expenses.taxes" },
        ] {
            let editing = RowEditing(row, editor: editor)
            change(&editing.fields)
            await #expect {
                _ = try await editing.save()
            } throws: {
                ($0 as? StaleEdit)?.now?.id == id
            }
        }
        await #expect(throws: StaleEdit.self) { try await editor.delete(row) }
        await #expect(throws: StaleEdit.self) { try await editor.void(row, note: "Twice") }
        let draft = try await editor.split(row)
        await #expect(throws: StaleEdit.self) { _ = try await editor.save(draft, of: row) }
        await #expect(throws: StaleEdit.self) {
            try await editor.override(row, amount: Money("-5.00"), date: row.date)
        }
        await #expect(throws: StaleEdit.self) { try await editor.removeSplit(row) }
        #expect(writes.calls.isEmpty)
    }

    @Test func aRowThatIsGoneIsNotChanged() async throws {
        backend.answer("/transactions/{id}") { _ in
            throw PurserError.refused(status: 404, code: nil, message: "", retryAfter: nil)
        }
        answer("/transactions/{id}/void")
        await #expect(throws: StaleEdit.self) { try await editor.delete(try sampleRow()) }
        #expect(writes.calls.isEmpty)
    }

    /// Its new date makes it a planned one, which is no change of anybody else's.
    @Test func aRowMovedAheadStillGetsItsCategory() async throws {
        serverHas("pending")
        let before = try #require(backend.handler(of: "/transactions/{id}"))
        backend.answer("/transactions/{id}") { [writes] request in
            if request.method != "GET" {
                writes.add(request)
            } else if writes.calls.isEmpty {
                return try before(request)
            }
            return try .synthetic(["id": "t1", "date": "2027-03-01", "status": "expected"])
        }
        let editing = RowEditing(
            try sampleRow(["status": "pending", "origin": "human", "waiting_for_bank": true]),
            editor: editor)
        editing.fields.date = LedgerDay("2027-03-01")!
        editing.fields.category = "expenses.taxes"
        _ = try await editing.save()
        #expect(writes.calls == ["PATCH /transactions/t1", "PATCH /transactions/t1"])
    }

    /// The date is saved and makes it a planned row; the category fails, and is saved again.
    @Test func aRetryKnowsWhatTheEditItselfMadeOfTheRow() async throws {
        let server = Mutex((status: "pending", id: "t1", refuses: true))
        backend.answer("/transactions/{id}") { [writes] request in
            try server.withLock { server in
                if request.method != "GET" {
                    writes.add(request)
                    if request.sent["category"] == nil {
                        server.status = "expected"
                    } else if server.refuses {
                        throw PurserError.unreachable("timed out")
                    }
                }
                return try .synthetic([
                    "id": .string(server.id), "date": "2027-03-01",
                    "status": .string(server.status),
                ])
            }
        }
        let editing = RowEditing(
            try sampleRow(["status": "pending", "origin": "human", "waiting_for_bank": true]),
            editor: editor)
        editing.fields.date = LedgerDay("2027-03-01")!
        editing.fields.category = "expenses.taxes"
        await #expect(throws: PurserError.self) { _ = try await editing.save() }
        // The bank's row takes its place between two tries.
        server.withLock { $0.status = "posted" }
        await #expect {
            _ = try await editing.save()
        } throws: {
            ($0 as? StaleEdit)?.sentence == "It is posted now. Nothing more was saved."
        }
        #expect(writes.calls.count == 2)
        server.withLock { ($0.status, $0.refuses) = ("expected", false) }
        guard case .done = try await editing.save() else {
            throw Unexpected(description: "not saved")
        }
        #expect(writes.calls.count == 3 && writes.last["category"] == "expenses.taxes")
    }

    // MARK: Categories and transfers

    /// A matched transfer without linked originals: the server wants it reviewed.
    @Test func aCategoryThatWouldUndoAMatchIsReviewed() async throws {
        let refusal = "this edit would unlink a transfer, unmerge a split or undo a match"
        answer("/transactions/{id}", ["detail": .string(refusal)], status: 422)
        answer("/transactions/{id}/edit-preview", Self.preview)
        answer(
            "/transactions/{id}/edit-apply", ["edit_id": "e1", "transaction_id": "t1"])
        let transfer = try sampleRow([
            "is_transfer": true, "transfer_account_path": "assets.savings",
        ])
        let editing = RowEditing(transfer, editor: editor)
        editing.fields.category = "expenses.taxes"
        guard case .review(let review) = try await editing.save() else {
            throw Unexpected(description: "no review")
        }
        #expect(
            writes.calls == ["PATCH /transactions/t1", "POST /transactions/t1/edit-preview"])
        #expect(writes.last["category"] == "expenses.taxes")
        try await editing.apply(review)
        _ = try await editing.save()
        #expect(writes.calls.count == 3, "what is saved is not sent again")
    }

    /// Any other refusal is told in the server's words.
    @Test func aCategoryTheServerRefusesIsNotReviewed() async throws {
        answer("/transactions/{id}", ["detail": "No such category."], status: 422)
        answer("/transactions/{id}/edit-preview", ["detail": "Not that either."], status: 422)
        let editing = RowEditing(try sampleRow(), editor: editor)
        editing.fields.category = "expenses.gone"
        await #expect {
            _ = try await editing.save()
        } throws: {
            ErrorWords($0).sentence == "No such category."
        }
    }

    @Test func anAccountWithTheSameAmountIsOfferedToLink() async throws {
        answer("/transactions/{id}")
        answer("/matching/confirm-transfer", ["rule_id": "r1"])
        answer("/matching/link-preview", ["repeats": false])
        read(
            "/matching/transfer-partners",
            [
                "window_days": 5,
                "rows": [
                    [
                        "id": "t7", "date": "2026-12-11", "amount": "4.5000", "payee": nil,
                        "description": "ONLINE TRANSFER", "days_apart": 1,
                    ]
                ],
            ])
        let row = try sampleRow()
        guard
            case .partners(let found, let target) = try await editor.setCategory(
                row, "[assets.savings]")
        else { throw Unexpected(description: "no partners") }
        #expect(writes.calls.isEmpty)
        let picker = editor.picker(found, target: target, of: row)
        await picker.read()
        #expect(picker.selection == "t7" && picker.rows.first?.note == "1 day apart")
        #expect(picker.noneAction?.hasPrefix("None, Record a Transfer to ") == true)
        #expect(try await editor.link(row, toPartner: picker) == "r1")
        // Money out of the row is the side that sends.
        let link = writes.sent(to: "/matching/confirm-transfer")
        #expect(link?["outgoing_id"] == "t1" && link?["incoming_id"] == "t7")
        _ = try await editor.setCategory(row, "[assets.savings]", asksPartners: false)
        #expect(writes.last["category"] == "[assets.savings]")
    }

    @Test func aPartnerReadThatFailsStopsNobody() async throws {
        answer("/transactions/{id}")
        guard
            case .done = try await editor.setCategory(try sampleRow(), "[assets.savings]")
        else { throw Unexpected(description: "not saved") }
        #expect(writes.calls == ["PATCH /transactions/t1"])
    }

    @Test func aSecuritiesTradeSaysThatARuleWaits() async throws {
        answer("/transactions/{id}", ["suggestion_id": "c1"])
        guard
            case .done(let notice, _) = try await editor.setCategory(
                try sampleRow(), CategoryChoice.securitiesTrade)
        else { throw Unexpected(description: "not saved") }
        #expect(writes.last == ["securities_trade": true])
        #expect(notice?.hasPrefix("Marked as a securities trade.") == true)
    }

    // MARK: New rows

    @Test func aNewRowsTransferIsRecommendedAtOnce() async throws {
        answer(
            "/transactions",
            [
                "id": "n1", "date": "2026-12-26", "status": "pending", "amount": "-40.0000",
                "transfer_candidates": [
                    [
                        "outgoing_id": "n1", "incoming_id": "t7", "transaction_id": "t7",
                        "account_name": "Rainy Day Savings", "date": "2026-12-25",
                        "days_apart": 1,
                    ]
                ],
            ])
        var fields = RowFields(date: try #require(page.today))
        fields.category = "expenses.dining"
        fields.amount = Money("-40.00")
        #expect(editor.canAdd && editor.hint(fields) != nil)
        #expect(try await editor.add(fields) == "n1")
        guard case .transfer(let pair)? = editor.recommendations(try sampleRow(["id": "n1"])).first
        else { throw Unexpected(description: "no recommendation") }
        #expect(pair.otherSide(from: "n1").subject == "A transfer to Rainy Day Savings")
        answer("/matching/transfer-candidates/reject")
        try await editor.reject(pair)
        #expect(editor.recommendations(try sampleRow(["id": "n1"])).isEmpty)
    }

    @Test(arguments: [
        PurserError.unreachable("timed out"), .unreadable("cut off"),
        .refused(status: 502, code: nil, message: "", retryAfter: nil),
    ]) func aRowWhoseAnswerWasLostIsAskedAbout(_ error: PurserError) async throws {
        let today = try #require(page.today)
        let rows = Mutex<[JSONValue]>([])
        backend.answer("/transactions") { [writes] request in
            if request.method == "GET" {
                return try .synthetic(["items": .array(rows.withLock { $0 }), "total": 0])
            }
            writes.add(request)
            throw error
        }
        let new = NewRowEditing(
            RowFields(
                date: today, payee: "Fourth coffee ", category: "expenses.dining",
                amount: Money("-4.75")), editor: editor)
        guard case .doubt(let none) = try await new.save() else {
            throw Unexpected(description: "no doubt")
        }
        #expect(none.found == nil && none.detail.contains("does not list it yet"))
        func row(_ id: String, _ amount: String, _ created: String) -> JSONValue {
            [
                "id": .string(id), "date": .day(today), "payee": "Fourth Coffee",
                "amount": .string(amount), "created_at": .string(created),
            ]
        }
        rows.withLock {
            $0 = [
                row("other", "4.7500", "2026-12-27T10:00:00Z"),
                row("old", "-4.7500", "2026-12-20T10:00:00Z"),
                row("new", "-4.7500", "2026-12-27T09:00:00Z"),
            ]
        }
        // Saved again as it stands, or changed first: the one that was sent is asked about.
        new.fields.amount = Money("-5.00")
        guard case .doubt(let some) = try await new.save() else {
            throw Unexpected(description: "no doubt")
        }
        #expect(some.found?.id == "new")
        #expect(writes.calls == ["POST /transactions"])
        guard case .doubt = try await new.saveAgain() else {
            throw Unexpected(description: "no doubt")
        }
        #expect(writes.calls.count == 2)
        backend.answer("/transactions") { request in
            guard request.method != "GET" else { throw PurserError.unreachable("") }
            return try .synthetic(["id": "n1", "date": .day(today), "status": "pending"])
        }
        guard case .done(let added) = try await new.saveAgain() else {
            throw Unexpected(description: "not saved")
        }
        #expect(added.id == "n1" && added.date == today)
    }

    @Test func aRowTheServerRefusedIsInNoDoubt() async throws {
        answer("/transactions", ["detail": "No such category."], status: 422)
        let new = NewRowEditing(
            RowFields(
                date: try #require(page.today), category: "expenses.gone", amount: Money("-1")),
            editor: editor)
        for count in 1...2 {
            await #expect(throws: PurserError.self) { _ = try await new.save() }
            #expect(writes.calls.count == count)
        }
    }

    // MARK: Splits

    /// A split entered on an account without a feed: pending, and no row of it is in-place edited.
    @Test func aPendingSplitOpensAgainAndIsRemoved() async throws {
        serverHas("pending")
        let row = try sampleRow(["status": "pending", "origin": "human", "split_lines": 2])
        #expect(editor.offers(row).edit == nil && editor.offers(row).openSplit)
        read(
            "/transactions/{id}",
            [
                "id": "t1", "date": "2026-12-10", "status": "pending", "amount": "-4.5000",
                "split": [
                    "account_path": "assets.checking",
                    "lines": [
                        ["target": "expenses.dining", "amount": "-3.0000"],
                        ["target": "expenses.taxes", "amount": "-1.5000"],
                    ],
                ],
            ])
        answer("/transactions/{id}/split")
        var draft = try await editor.split(row)
        #expect(draft.isSaved && draft.lines.count == 2)
        draft.setAmount(Money("-2.50"), of: draft.lines[0].id)
        draft.setAmount(Money("-2.00"), of: draft.lines[1].id)
        guard case .done = try await editor.save(draft, of: row) else {
            throw Unexpected(description: "not saved")
        }
        try await editor.removeSplit(row)
        #expect(
            writes.calls == ["PUT /transactions/t1/split", "DELETE /transactions/t1/split"])
    }

    @Test func aRowThatWaitsForItsBankSaysWhatBecomesOfIt() {
        let today = LedgerDay("2026-12-26")!
        func saved(
            _ category: String, on day: String = "2026-12-26", feed: Bool = true,
            isHidden: Bool = true
        ) -> String? {
            func account(_ path: String) -> FedAccount {
                FedAccount(path: path, name: path, type: "checking", hasFeed: feed)
            }
            return NewRow(
                account: account("assets.joint"),
                fields: RowFields(date: LedgerDay(day)!, category: category),
                other: RowFields.account(category).map(account), today: today
            ).saved(isHidden: isHidden)
        }
        let counts =
            "Saved. It counts from its date and remains not cleared until it matches."
        let ahead = " Dated ahead, it is listed under Upcoming until its date."
        let out = "Saved. It stays out of the balance until it matches the bank's transaction."
        #expect(saved("expenses.coffee") == counts)
        #expect(saved("expenses.coffee", on: "2026-12-30") == counts + ahead)
        #expect(saved("expenses.coffee", on: "2026-12-30", isHidden: false) == counts)
        #expect(saved("[assets.savings]") == out)
        #expect(saved("expenses.coffee", feed: false) == nil, "nothing to wait for")
    }

    @Test func aNewSplitIsSavedAndAPostedOneReviewed() async throws {
        answer("/transactions/{id}/split")
        answer("/transactions/{id}/edit-preview", Self.preview)
        read(
            "/transactions/{id}",
            [
                "id": "t1", "date": "2026-12-10", "status": "posted", "amount": "-4.5000",
                "split": [
                    "account_path": "assets.checking",
                    "lines": [
                        ["target": "expenses.dining", "amount": "-3.0000"],
                        ["target": "expenses.taxes", "amount": "-1.5000"],
                    ],
                ],
            ])
        let plain = try sampleRow()
        var draft = try await editor.split(plain)
        #expect(!draft.isSaved)
        draft.setAmount(Money("-3"), of: draft.lines[0].id)
        draft.setCategory("expenses.taxes", of: draft.lines[1].id)
        draft.fillLast()
        guard case .done = try await editor.save(draft, of: plain) else {
            throw Unexpected(description: "not saved")
        }
        #expect(writes.calls == ["PUT /transactions/t1/split"])
        #expect(writes.last["dry_run"] == false)
        let split = try sampleRow(["split_lines": 2])
        let saved = try await editor.split(split)
        #expect(saved.isSaved && saved.problem == nil)
        guard case .review = try await editor.save(saved, of: split) else {
            throw Unexpected(description: "no review")
        }
        #expect(writes.last["lines"]?.elements.count == 2)
        try await editor.removeSplit(split)
        #expect(writes.calls.last == "DELETE /transactions/t1/split")
    }

    // MARK: One row

    @Test func eachCommandIsOneCall() async throws {
        for path in [
            "/transactions/{id}/void", "/transactions/{id}/post",
            "/transactions/{id}/unlink-transfer", "/transactions/{id}/accept-adjustment",
            "/value-changes/{id}/reverse", "/merges/{id}", "/expected/{id}/skip",
            "/transactions/{id}",
        ] { answer(path) }
        answer("/expected/{id}/enter", ["status": "expected"])
        let row = try sampleRow(["merge": ["merge_id": "m1", "covers": []]])
        try await editor.void(row, note: " Twice ")
        #expect(writes.last == ["dry_run": false, "note": "Twice"])
        try await editor.delete(row)
        try await editor.post(row)
        try await editor.unlink(row)
        try await editor.acceptAdjustment(row, note: "")
        try await editor.reverseValueChange(row)
        try await editor.unmerge(row)
        try await editor.skip(row)
        #expect(
            try await editor.enter(row) == "Waiting for review of the proposed match.")
        #expect(
            writes.calls == [
                "POST /transactions/t1/void", "POST /transactions/t1/void",
                "POST /transactions/t1/post", "POST /transactions/t1/unlink-transfer",
                "POST /transactions/t1/accept-adjustment", "POST /value-changes/t1/reverse",
                "DELETE /merges/m1", "POST /expected/t1/skip", "POST /expected/t1/enter",
            ])
        // An override that changes nothing would only pin the occurrence.
        try await editor.override(row, amount: Money("-4.50"), date: row.date)
        #expect(writes.calls.count == 9)
        try await editor.override(row, amount: Money("-5.00"), date: row.date)
        #expect(writes.last["amount"] == "-5.00" && writes.last["date"] == nil)
    }

    @Test func aMatchOffersTheBanksText() async throws {
        read(
            "/matching/proposed",
            [["id": "m1", "expected_id": "e1", "posted_id": "t1", "schedule_name": "Rent"]])
        answer(
            "/matching/{id}/confirm",
            ["bank_text": ["accepted": false, "offer": "RENT 4411", "schedule_id": "s1"]])
        answer("/schedules/{id}")
        session.reads?.refresh("/matching/proposed")
        let row = try sampleRow()
        let editor = editor
        await eventually("the match") { !editor.recommendations(row).isEmpty }
        guard case .match(let match)? = editor.recommendations(row).first else {
            throw Unexpected(description: "no match")
        }
        let question = try #require(try await editor.confirm(match))
        #expect(question.label == "Rent" && question.text == "RENT 4411")
        #expect(question.done("RENT") == "Rent now also matches the bank text RENT.")
        try await editor.add("RENT", to: question)
        #expect(writes.calls == ["POST /matching/m1/confirm", "PATCH /schedules/s1"])
        #expect(writes.last == ["add_payee_match_text": "RENT"])
    }

    // MARK: Payees

    @Test func typingOffersNamesAndKeepsTheTypedText() async throws {
        backend.answer("/payees") { request in
            let sought = request.query.first { $0.name == "q" }?.value ?? ""
            return try .synthetic([
                "items": .array(
                    (0..<10).map {
                        [
                            "payee": .string("\(sought) \($0)"), "count": 1,
                            "category": "expenses.dining",
                        ]
                    })
            ])
        }
        let completion = PayeeCompletion(
            account: "assets.checking", client: editor.client, pause: .milliseconds(1))
        var found: [[PayeeChoice]] = []
        completion.type("Con") { found.append($0) }
        completion.type("Fourth") { found.append($0) }
        await eventually("the names") { !found.isEmpty }
        #expect(found.count == 1 && found[0].count == 8)
        #expect(found[0][0].payee == "Fourth 0" && found[0][0].category == "expenses.dining")
        completion.type(" ") { found.append($0) }
        #expect(found.last == [])
        completion.type("Late") { found.append($0) }
        completion.close()
        try await Task.sleep(for: .milliseconds(30))
        #expect(found.count == 2)
    }
}

private struct Unexpected: Error, CustomStringConvertible {
    let description: String
}
