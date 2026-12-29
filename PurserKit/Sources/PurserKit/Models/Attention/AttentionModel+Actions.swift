import Foundation
import PurserAPI

/// What the buttons send. Each write marks its item busy, says on the item why it failed, and
/// throws, so that the page offers Undo only for what was done.
extension AttentionModel {
    /// Does what a button says. Those that need a sheet or a question first come from the page
    /// through the calls further down.
    public func perform(_ action: AttentionAction, on id: String) async throws {
        switch action {
        case .accept: try await decide(id, "accept")
        case .reject(let scope): try await decide(id, "reject", scope)
        case .snooze: try await decide(id, "snooze")
        case .undo: try await undo(id)
        case .move(let day): try await move(id, to: day)
        case .remind: try await remind(id)
        case .choose(let entry, let bank): choose(entry: entry, bank: bank, on: id)
        case .confirmBoth: try await confirmBoth(id)
        case .reviewIndividually: reviewApart(id)
        case .compareAgain:
            if let card = card(id) { lookUpCompetitor(card.id) }
            rebuild()
        case .evidence: showEvidence(id)
        case .updateSchedule, .confirmWithin, .confirmAnyAmount, .activateRule:
            try await answer(id, action)
        case .noThanks, .leaveDraft: dropQuestion(id)
        case .sendToReview, .detach: try await takeBack(id)
        case .snoozeOther: try await dismissOther(id, "snooze")
        case .hideOther: try await dismissOther(id, "never")
        case .addBankText:
            if case .bankText(_, _, let text)? = decided[id]?.questions.first {
                try await addBankText(text, on: id)
            }
        case .find, .settle, .chooseDate, .skip, .editSchedule, .editEntry, .link, .pick,
            .editFirst, .review, .go, .menu:
            break
        }
    }

    // MARK: Writing

    /// One write about an item or a group.
    private func write(_ id: String, _ work: () async throws -> Void) async throws {
        // A second press while the first is on its way does nothing.
        guard busy.insert(id).inserted else { throw CancellationError() }
        problems[id] = nil
        rebuild()
        defer {
            busy.remove(id)
            rebuild()
        }
        do { try await work() } catch {
            if let error = PurserError(thrown: error) {
                problems[id] = ErrorWords(error).sentence
                throw error
            }
            throw error
        }
    }

    private func finish(
        _ id: String, _ status: String, undo: Decided.Undo? = nil, questions: [Question] = [],
        canPick: Bool = false
    ) {
        guard let item = item(id) ?? decided[id]?.item else { return }
        decided[id] = Decided(
            item: decided[id]?.item ?? item, card: card(id), status: status, undo: undo,
            questions: questions,
            canPick: canPick)
        busy.remove(id)
        rebuild()
        refresh()
        // A question it leaves is answered first.
        if questions.isEmpty { advance(from: id) }
    }

    // MARK: Suggestions

    private func decide(
        _ id: String, _ decision: String, _ scope: AttentionAction.Reject = .exact,
        edits: [String: JSONValue] = [:]
    ) async throws {
        guard let card = card(id) else { return }
        try await write(id) {
            var body: [String: JSONValue] = [
                "decision": .string(decision), "reject_scope": .string(scope.rawValue),
            ]
            if !edits.isEmpty { body["edits"] = .object(edits) }
            guard let answer = try await send(card, id, .object(body)) else { return }
            took(card, id, decision, answer)
        }
    }

    /// Accepts a recommendation with what the person changed in its draft.
    func accept(_ id: String, edits: [String: JSONValue]) async throws {
        try await decide(id, edits.isEmpty ? "accept" : "edit_then_accept", edits: edits)
    }

    /// Nil when it was decided somewhere else meanwhile: the item then says so.
    private func send(_ card: Suggestion, _ id: String, _ body: JSONValue) async throws -> Decision?
    {
        do {
            return try await client.write(
                .json("POST", "/suggestions/\(card.id)/decide", body)
            ).decode(Decision.self)
        } catch let error as PurserError {
            guard case .refused(let status, _, _, _, _) = error, [404, 409, 422].contains(status),
                await isDecided(card.id)
            else { throw error }
            finish(id, ErrorWords(error).sentence)
            return nil
        }
    }

    /// Whether a card that was refused is no longer open.
    private func isDecided(_ card: String) async -> Bool {
        struct Card: Decodable { let status: String }
        do {
            return try await client.get(.get("/suggestions/\(card)"), as: Card.self).status
                != "open"
        } catch PurserError.refused(status: 404, _, _, _, _) { return true } catch { return false }
    }

    private func took(
        _ card: Suggestion, _ id: String, _ decision: String, _ answer: Decision
    ) {
        let undo = Decided.Undo.suggestion(card.id)
        switch (card.kind, decision) {
        case (_, "snooze"): finish(id, "Snoozed for 30 days.")
        case ("match", "accept"):
            finish(
                id, "Confirmed.", undo: undo,
                questions: questions(
                    answer, card.draft.text("label") ?? "", on: card.draft.text("account")))
        case ("match", _): finish(id, "Not this one.", undo: undo, canPick: true)
        case ("split_backing", "reject"): finish(id, "Not this one.", undo: undo)
        // The server's undo of this one keeps the card rejected, so it is not offered.
        case ("split_backing", _): finish(id, "Matched to the split entry.")
        case (_, "reject"): finish(id, "Rejected. Purser remembers it.")
        case ("trade_rule", _):
            finish(
                id, "Rule created as a draft.",
                questions: answer.rule.map {
                    [.rule(id: $0.id, projected: answer.projectedMatches ?? 0)]
                } ?? [])
        case ("sign_change", _):
            finish(
                id,
                "Acknowledged. Purser tells you again only if the bank re-sends another "
                    + "transaction this way.")
        case ("schedule", _): finish(id, "Scheduled transaction created.")
        case ("split", _): finish(id, "Split as suggested.")
        case ("transfer_pair", _): finish(id, "Linked as one transfer.")
        default: finish(id, "Done.")
        }
    }

    private func questions(
        _ answer: Decision, _ label: String, on account: String?
    ) -> [Question] {
        var questions: [Question] = []
        if let offer = answer.priceChangeOffer {
            questions.append(
                .price(
                    schedule: offer.scheduleId, label: label, from: offer.fromAmount,
                    to: offer.toAmount, account: account))
        }
        if let offer = answer.amountMatchOffer {
            questions.append(
                .amount(
                    schedule: offer.scheduleId, label: label, percent: offer.suggestedPercent))
        }
        return questions + bankText(answer.match?.bankText, label)
    }

    private func bankText(_ answer: Components.Schemas.MatchBankTextOut?, _ label: String)
        -> [Question]
    {
        guard let answer, let offer = answer.offer, !offer.isEmpty else { return [] }
        return [.bankText(schedule: answer.scheduleId, label: label, text: offer)]
    }

    /// Links a possible transfer, or matches a bank row to its split entry.
    public func link(_ id: String, options: LinkOptions) async throws {
        guard let card = card(id) else { return }
        try await write(id) {
            let body: JSONValue = [
                "decision": "accept", "reject_scope": "exact",
                "create_rule": .bool(options.makesRule),
                "link_earlier": .bool(options.linksEarlier),
                "confirm_links": options.linksEarlier
                    ? .number(Decimal(options.earlierCount)) : .null,
            ]
            guard let answer = try await send(card, id, body) else { return }
            took(card, id, "accept", answer)
        }
    }

    /// Matches the scheduled row of a match that was not the one to `posted`.
    public func pick(_ posted: String, for id: String) async throws {
        guard let card = card(id), let expected = card.draft.text("expected_id")
        else { return }
        try await write(id) {
            let answer = try await client.write(
                .json(
                    "POST", "/matching/match",
                    ["expected_id": .string(expected), "posted_id": .string(posted)])
            ).decode(Components.Schemas.MatchOut.self)
            finish(
                id, "Matched to the transaction you picked.",
                questions: bankText(answer.bankText, card.draft.text("label") ?? ""))
        }
    }

    // MARK: Matches together

    private func confirmBoth(_ id: String) async throws {
        guard let rivals = rivals(id), let picks = chosen[id], picks.count == 2 else { return }
        let labels = rivals.drafts.map { $0.text("label") ?? "" }
        try await write(id) {
            let matches = try await client.write(
                .json(
                    "POST", "/matching/confirm-proposals",
                    [
                        "suggestion_ids": [
                            .string(rivals.first.id), .string(rivals.other.suggestionId),
                        ],
                        "match_ids": [
                            .string(rivals.other.sourceMatchId), .string(rivals.other.matchId),
                        ],
                        "swapped": .bool(picks[0] == 1),
                    ])
            ).decode([Components.Schemas.MatchOut].self)
            finish(
                id, "Both matches confirmed.", undo: .pair(matches.map(\.id)),
                questions: zip(matches, labels).flatMap { bankText($0.bankText, $1) })
        }
    }

    private func reviewApart(_ id: String) {
        guard let rivals = rivals(id) else { return }
        reviewedApart.formUnion([rivals.first.id, rivals.other.suggestionId])
        chosen[id] = nil
        rebuild()
        open(Self.id(of: rivals.first))
    }

    /// Confirms every match nothing argues against, one after another. Gives those it confirmed.
    public func confirmSmall(_ type: String) async throws -> [String] {
        let cards = smallMatches
        var done: [String] = []
        var failures: [String] = []
        try await write(type) {
            for card in cards {
                let id = Self.id(of: card)
                do {
                    try await decide(id, "accept")
                    if decided[id]?.undo != nil { done.append(id) }
                } catch let error as PurserError {
                    failures.append(ErrorWords(error).sentence)
                }
            }
        }
        if let first = failures.first {
            problems[type] = "\(failures.count) could not be confirmed: \(first)"
            rebuild()
        }
        return done
    }

    // MARK: Undo

    /// Takes a decision back. The item is as it was once the server's list has it again.
    public func undo(_ id: String) async throws {
        guard let decision = decided[id], let undo = decision.undo, !decision.isReturning else {
            return
        }
        try await write(id) {
            try await send(undo)
            decided[id]?.isReturning = true
            open(id)
            refresh()
            forgetReturning(id)
        }
    }

    private func send(_ undo: Decided.Undo) async throws {
        let request: APIRequest =
            switch undo {
            case .suggestion(let card):
                APIRequest(method: "POST", path: "/suggestions/\(card)/undo")
            case .pair(let matches):
                .json(
                    "POST", "/matching/undo-proposals",
                    ["match_ids": .array(matches.map { .string($0) })])
            case .otherUncategorized:
                .json(
                    "POST", "/attention/dismiss",
                    ["kind": "uncategorized_other", "decision": "restore"])
            }
        _ = try await client.write(request)
    }

    /// The list can come back without it: the server knows better.
    private func forgetReturning(_ id: String) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard let self, decided[id]?.isReturning == true else { return }
            decided[id] = nil
            rebuild()
        }
    }

    // MARK: What a decision leaves to answer

    private func dropQuestion(_ id: String) {
        guard decided[id]?.questions.isEmpty == false else { return }
        decided[id]?.questions.removeFirst()
        rebuild()
        if decided[id]?.questions.isEmpty == true { advance(from: id) }
    }

    private func answer(_ id: String, _ action: AttentionAction) async throws {
        guard let question = decided[id]?.questions.first else { return }
        switch (question, action) {
        case (.price(let schedule, let label, _, let to, let account), .updateSchedule):
            try await patch(
                schedule, ["amount": .string(to)], id,
                "\(label) is now \(words(on: account).money(to)).")
        case (.amount(let schedule, let label, let percent?), .confirmWithin):
            try await patch(
                schedule, ["amount_match": "within", "within_percent": .string(percent)], id,
                "\(label) is now confirmed automatically within \(values.plainPercent(percent)).")
        case (.amount(let schedule, let label, _), .confirmAnyAmount):
            try await patch(
                schedule, ["amount_match": "any"], id,
                "\(label) is now confirmed automatically at any amount.")
        case (.rule(let rule, _), .activateRule):
            try await write(id) {
                _ = try await client.write(
                    .json("POST", "/rules/\(rule)/state", ["state": "active"]))
                answered(id, "The rule is active.")
            }
        default: break
        }
    }

    /// Adds the bank text as the person left it.
    public func addBankText(_ text: String, on id: String) async throws {
        guard case .bankText(let schedule, let label, _)? = decided[id]?.questions.first else {
            return
        }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        try await patch(
            schedule, ["add_payee_match_text": .string(text)], id,
            "\(label) now also matches the bank text \(text).")
    }

    private func patch(_ schedule: String, _ body: JSONValue, _ id: String, _ note: String)
        async throws
    {
        try await write(id) {
            _ = try await client.write(.json("PATCH", "/schedules/\(schedule)", body))
            answered(id, note)
        }
    }

    private func answered(_ id: String, _ note: String) {
        decided[id]?.notes.append(note)
        busy.remove(id)
        dropQuestion(id)
        refresh()
    }

    private func showEvidence(_ id: String) {
        guard let card = card(id) else { return }
        if evidence.removeValue(forKey: id) != nil { return rebuild() }
        evidence[id] = .loading
        rebuild()
        Task { [weak self, client] in
            let read = await Result<Suggestion, PurserError>.reading {
                try await client.get(.get("/suggestions/\(card.id)"), as: Suggestion.self)
            }
            guard let self, let read, evidence[id] != nil else { return }
            evidence[id] = Self.taken(read.map { $0.evidence ?? .null }, over: .loading)
            rebuild()
        }
    }

    // MARK: Planned rows

    /// A row the server settled some other way meanwhile says how, and nothing is changed.
    private func act(
        _ id: String, _ verb: String, _ body: JSONValue? = nil,
        _ done: (Bill, ActionAnswer) -> String
    )
        async throws
    {
        guard let bill = bill(id) else { return }
        let path = "/expected/\(bill.id)/\(verb)"
        try await write(id) {
            let answer = try await client.send(
                body.map { .json("POST", path, $0) } ?? APIRequest(method: "POST", path: path))
            if let error = PurserError(answer) {
                guard case .refused(409, .some, _, _, let resolution) = error else { throw error }
                let found = resolution.flatMap {
                    try? $0.decode(Components.Schemas.ResolutionOut.self)
                }
                finish(id, words(on: bill.row.accountId).settled(bill.name, by: found))
                throw CancellationError()
            }
            let read = try answer.decode(ActionAnswer.self)
            finish(id, done(bill, read), questions: bankText(read.bankText, bill.name))
        }
    }

    typealias ActionAnswer = Components.Schemas.ActionOut

    private func move(_ id: String, to day: LedgerDay) async throws {
        try await reschedule(id, to: day)
    }

    public func reschedule(_ id: String, to day: LedgerDay) async throws {
        try await act(id, "reschedule", ["date": .string(day.iso)]) { bill, _ in
            "\(bill.name) is now expected \(values.day(day))."
        }
    }

    private func remind(_ id: String) async throws {
        try await act(id, "remind") { bill, answer in
            "You will see \(bill.name) again tomorrow (\(words().day(answer.remindOn)))."
        }
    }

    public func skip(_ id: String) async throws {
        try await act(id, "skip") { bill, _ in
            "\(bill.name) is \(bill.isRecurring ? "skipped" : "cancelled")."
        }
    }

    /// Links a planned row to a bank transaction.
    public func link(_ id: String, to posted: String) async throws {
        try await act(id, "link", ["posted_id": .string(posted)]) { bill, _ in
            "\(bill.name) is linked to its bank transaction."
        }
    }

    /// Records a planned row where no bank will. `amount` is as typed, without a sign.
    public func settle(_ id: String, amount: Money, on day: LedgerDay) async throws {
        guard let bill = bill(id) else { return }
        // Only the planned amount says which way the money goes, and a guess could turn a payment
        // into a deposit.
        guard let isOut = bill.row.amount.flatMap({ Money($0) })?.isNegative else {
            throw RowProblem(
                field: .amount,
                sentence: "\(bill.name) has no planned amount, so nothing says whether it is paid "
                    + "or received. Nothing was recorded.")
        }
        let signed = amount.isNegative == isOut ? amount : amount.negated
        try await act(id, "settle", ["amount": .string(signed.string), "date": .string(day.iso)]) {
            bill, _ in
            let shown = words(on: bill.row.accountId).money(signed.string)
            return "\(bill.name) is recorded: \(shown) on \(values.day(day))."
        }
    }

    // MARK: The other types

    private func takeBack(_ id: String) async throws {
        guard let server = id.split(separator: ":").last else { return }
        let isAttached = attached.value?.contains { $0.suggestionId == server } == true
        try await write(id) {
            _ = try await client.write(
                APIRequest(
                    method: "POST",
                    path: isAttached
                        ? "/suggestions/\(server)/undo" : "/matching/\(server)/review"))
            finish(id, "Sent back for your review.")
        }
    }

    private func dismissOther(_ id: String, _ decision: String) async throws {
        try await write(id) {
            let answer = try await client.write(
                .json(
                    "POST", "/attention/dismiss",
                    ["kind": "uncategorized_other", "decision": .string(decision)])
            ).decode(Components.Schemas.DismissOut.self)
            finish(
                id,
                answer.until.map { "Snoozed until \(words().day($0))." }
                    ?? "Hidden. It won't show here again.", undo: .otherUncategorized)
        }
    }

    /// What Dismiss All asks. Nil for a type the server does not dismiss whole.
    public func dismissAllQuestion(_ type: String) -> (question: String, detail: String)? {
        groups.first { $0.id == type }.flatMap {
            AttentionWords.dismissAll(type, count: $0.count)
        }
    }

    /// Rejects every open one of a type for good. The count goes with it, so one filed since it
    /// was read is refused, not dismissed unseen.
    public func dismissAll(_ type: String, count: Int) async throws {
        statuses[type] = nil
        try await write(type) {
            var body: [String: JSONValue] = [
                "kind": .string(type), "decision": "reject",
                "confirm_count": .number(Decimal(count)),
            ]
            if let account { body["account"] = .string(account) }
            do {
                let answer = try await client.write(
                    .json("POST", "/attention/dismiss", .object(body))
                ).decode(Components.Schemas.DismissOut.self)
                statuses[type] = "Dismissed \(answer.dismissed ?? 0)."
                refresh()
            } catch PurserError.refused(let status, let code, let message, let retry, _) {
                refresh()
                throw PurserError.refused(
                    status: status, code: code,
                    message: message.contains("confirm_count=")
                        ? "The list changed since this page loaded. Check it and dismiss again."
                        : message, retryAfter: retry)
            }
        }
    }

    /// A newer price of a holding, by hand. Every holding of the symbol is valued from it.
    public func recordPrice(_ close: Money, of symbol: String, on day: LedgerDay, item id: String)
        async throws
    {
        try await write(id) {
            _ = try await client.write(
                .json(
                    "POST", "/prices",
                    [
                        "symbol": .string(symbol), "date": .string(day.iso),
                        "close": .string(close.string),
                    ]))
            savedPrices["\(id):\(symbol)"] = "Recorded price for \(symbol)."
            busy.remove(id)
            rebuild()
            refresh()
            reads.refresh("/holdings/summary")
            if item(id)?.status != nil { advance(from: id) }
        }
    }
}
