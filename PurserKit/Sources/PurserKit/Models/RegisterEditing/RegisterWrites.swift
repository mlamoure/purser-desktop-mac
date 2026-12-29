import Foundation

/// Every change the register makes on the server, each as the one call it is. Nothing else of the
/// account page writes to a transaction, but for its cleared mark.
enum RegisterWrites {
    // MARK: New rows

    /// `amount` with its sign: negative is money out.
    static func add(
        account: String, category: String, amount: Money, date: LedgerDay, status: String,
        payee: String, memo: String
    ) -> APIRequest {
        var body: [String: JSONValue] = [
            "account": .string(account), "category": .string(category),
            "amount": .string(amount.string), "date": .day(date), "status": .string(status),
        ]
        body.set("payee", payee)
        body.set("memo", memo)
        return .json("POST", "/transactions", .object(body))
    }

    /// `amount` without a sign: the two accounts say which way it goes.
    static func addTransfer(
        from: String, to: String, amount: Money, date: LedgerDay, status: String,
        payee: String, memo: String
    ) -> APIRequest {
        var body: [String: JSONValue] = [
            "from_account": .string(from), "to_account": .string(to),
            "amount": .string(amount.string), "date": .day(date), "status": .string(status),
        ]
        body.set("payee", payee)
        body.set("memo", memo)
        return .json("POST", "/transactions/transfer", .object(body))
    }

    // MARK: Fields

    /// Changes only what `changes` names. On a posted row the server records a correction.
    static func update(_ id: String, _ changes: [String: JSONValue]) -> APIRequest {
        .json("PATCH", "/transactions/\(id)", .object(changes))
    }

    /// `account` is the side that keeps the row when a transfer goes back to a category.
    static func category(_ id: String, _ value: String, account: String) -> APIRequest {
        value == CategoryChoice.securitiesTrade
            ? update(id, ["securities_trade": true])
            : update(id, ["category": .string(value), "account": .string(account)])
    }

    /// A note, on any row: no correction is recorded.
    static func memo(_ id: String, _ memo: String) -> APIRequest {
        .json("PUT", "/transactions/\(id)/memo", ["memo": .text(memo)])
    }

    // MARK: Posted rows

    /// Says what the edit would do, and changes nothing.
    static func previewEdit(_ id: String, _ body: [String: JSONValue]) -> APIRequest {
        .json("POST", "/transactions/\(id)/edit-preview", .object(body))
    }

    static func undoEdit(_ edit: String) -> APIRequest {
        APIRequest(method: "POST", path: "/transactions/edits/\(edit)/undo")
    }

    /// The edit that was previewed, and no other: the token is of that preview. The same
    /// `retryKey` never applies it twice.
    static func applyEdit(
        _ id: String, _ body: [String: JSONValue], token: String, retryKey: String,
        removesMatches: Bool
    ) -> APIRequest {
        let review: [String: JSONValue] = [
            "preview_token": .string(token), "retry_key": .string(retryKey),
            "remove_matches": .bool(removesMatches),
        ]
        return .json(
            "POST", "/transactions/\(id)/edit-apply",
            .object(body.merging(review) { _, review in review }))
    }

    // MARK: Splits

    static func split(_ id: String, _ lines: [JSONValue]) -> APIRequest {
        .json("PUT", "/transactions/\(id)/split", ["lines": .array(lines), "dry_run": false])
    }

    static func removeSplit(_ id: String) -> APIRequest {
        APIRequest(method: "DELETE", path: "/transactions/\(id)/split")
    }

    /// Takes back what Purser matched on its own.
    static func undoSuggestion(_ id: String) -> APIRequest {
        APIRequest(method: "POST", path: "/suggestions/\(id)/undo")
    }

    static func unmerge(_ mergeID: String) -> APIRequest {
        APIRequest(method: "DELETE", path: "/merges/\(mergeID)")
    }

    // MARK: Recommendations

    static func decide(_ suggestion: String, _ decision: JSONValue) -> APIRequest {
        .json("POST", "/suggestions/\(suggestion)/decide", decision)
    }

    static func confirmMatch(_ id: String) -> APIRequest {
        APIRequest(method: "POST", path: "/matching/\(id)/confirm")
    }

    static func rejectMatch(_ id: String) -> APIRequest {
        APIRequest(method: "POST", path: "/matching/\(id)/reject")
    }

    /// Links two rows into one transfer, with the rule for the next ones where one is wanted.
    static func link(outgoing: String, incoming: String, _ options: LinkOptions) -> APIRequest {
        var body: [String: JSONValue] = [
            "outgoing_id": .string(outgoing), "incoming_id": .string(incoming),
            "create_rule": .bool(options.makesRule),
        ]
        if options.makesRule, options.linksEarlier {
            body["link_earlier"] = true
            // The number that was shown: the server refuses when it is another one by now.
            body["confirm_links"] = .number(Decimal(options.earlierCount))
        }
        return .json("POST", "/matching/confirm-transfer", .object(body))
    }

    /// These two are never offered or linked again.
    static func reject(_ pair: TransferPair) -> APIRequest {
        if let card = pair.suggestionID {
            return decide(card, ["decision": "reject", "reject_scope": "exact"])
        }
        return .json(
            "POST", "/matching/transfer-candidates/reject",
            ["outgoing_id": .string(pair.outgoingID), "incoming_id": .string(pair.incomingID)])
    }

    static func unlink(_ id: String) -> APIRequest {
        APIRequest(method: "POST", path: "/transactions/\(id)/unlink-transfer")
    }

    // MARK: One row

    static func void(_ id: String, note: String) -> APIRequest {
        var body: [String: JSONValue] = ["dry_run": false]
        body.set("note", note)
        return .json("POST", "/transactions/\(id)/void", .object(body))
    }

    /// A manual transaction, which the history keeps as void.
    static func delete(_ id: String) -> APIRequest {
        APIRequest(method: "POST", path: "/transactions/\(id)/void")
    }

    static func restore(_ id: String) -> APIRequest {
        APIRequest(method: "POST", path: "/transactions/\(id)/restore")
    }

    static func post(_ id: String) -> APIRequest {
        APIRequest(method: "POST", path: "/transactions/\(id)/post")
    }

    static func acceptAdjustment(_ id: String, note: String) -> APIRequest {
        var body: [String: JSONValue] = [:]
        body.set("note", note)
        return body.isEmpty
            ? APIRequest(method: "POST", path: "/transactions/\(id)/accept-adjustment")
            : .json("POST", "/transactions/\(id)/accept-adjustment", .object(body))
    }

    static func reverseValueChange(_ id: String) -> APIRequest {
        APIRequest(method: "POST", path: "/value-changes/\(id)/reverse")
    }

    static func askModel(_ id: String) -> APIRequest {
        .json(
            "POST", "/categorize/ask", ["transaction_ids": [.string(id)], "dry_run": false])
    }

    // MARK: Occurrences

    static func enter(_ id: String) -> APIRequest {
        APIRequest(method: "POST", path: "/expected/\(id)/enter")
    }

    static func skip(_ id: String) -> APIRequest {
        APIRequest(method: "POST", path: "/expected/\(id)/skip")
    }

    /// Matches an expected row to the bank row that paid it.
    static func pay(_ expected: String, with bankRow: String) -> APIRequest {
        .json(
            "POST", "/matching/match",
            ["expected_id": .string(expected), "posted_id": .string(bankRow)])
    }

    /// Matches a manual transfer to a transfer the bank sent.
    static func linkExpected(_ expected: String, to bankRow: String) -> APIRequest {
        .json("POST", "/expected/\(expected)/link", ["posted_id": .string(bankRow)])
    }

    static func addBankText(schedule: String, _ text: String) -> APIRequest {
        .json("PATCH", "/schedules/\(schedule)", ["add_payee_match_text": .text(text)])
    }
}

extension [String: JSONValue] {
    /// Puts a text in without the space around it, or leaves the key out when nothing is left.
    fileprivate mutating func set(_ key: String, _ text: String) {
        if case .string(let text) = JSONValue.text(text) { self[key] = .string(text) }
    }
}
