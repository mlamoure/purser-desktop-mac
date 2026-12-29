import Foundation
import PurserAPI

/// Two scheduled rows that could each take the other's bank transaction. The server says which two;
/// the person says which is which, and both are confirmed in one call.
extension AttentionModel {
    typealias Competitor = Components.Schemas.CompetingProposalOut

    /// A pair on the page: the first card and the server's word on the other.
    struct Rivals {
        let first: Suggestion
        let second: JSONValue
        let other: Competitor

        var drafts: [JSONValue] { [first.draft, second] }
    }

    func rivals(of card: Suggestion) -> Rivals? {
        guard let other = competitors[card.id]?.value?.flatMap(\.self),
            let draft = try? JSONValue(encoding: other.draft)
        else { return nil }
        return Rivals(first: card, second: draft, other: other)
    }

    private func pairID(_ rivals: Rivals) -> String {
        "pair:" + [rivals.first.id, rivals.other.suggestionId].sorted().joined(separator: ":")
    }

    /// The pair behind an item.
    func rivals(_ item: String) -> Rivals? {
        allCards.lazy.filter { $0.kind == "match" }.compactMap { self.rivals(of: $0) }
            .first { self.pairID($0) == item }
    }

    /// The matches, with two that compete as one item.
    func matchItems(_ cards: [Suggestion], _ type: String) -> [Item] {
        var paired: Set<String> = []
        var items: [Item] = []
        for card in cards where !paired.contains(card.id) {
            if let rivals = rivals(of: card), !reviewedApart.contains(card.id),
                !reviewedApart.contains(rivals.other.suggestionId),
                !isDecided(Self.id(of: card))
            {
                paired.insert(rivals.other.suggestionId)
                items.append(pairItem(rivals, type))
                continue
            }
            var item = matchItem(card, type)
            switch competitors[card.id] {
            case .loading where card.draft.text("reason") == "ambiguous":
                item.lines.append(.quiet("Checking for competing matches…"))
            case .failed(let error):
                item.lines.append(
                    .warning(
                        "Could not look up competing matches. \(ErrorWords(error).sentence)"))
                item.buttons.append(.init(action: .compareAgain, title: "Retry Comparison"))
            default: break
            }
            items.append(item)
        }
        return items
    }

    private func pairItem(_ rivals: Rivals, _ type: String) -> Item {
        let id = pairID(rivals)
        var item = Item(id, type: type, title: title(rivals))
        item.links =
            [rivals.first.id, rivals.other.suggestionId]
            + rivals.drafts.flatMap { [$0.text("expected_id"), $0.text("posted_id")] }
            .compactMap(\.self)
        item.facts =
            "\(accountName(of: rivals.first.draft)) · Two bank transactions could fit these entries"
        item.badges = [.init(text: "2 possible pairings", tone: .warning)]
        let choices = rivals.drafts.map { draft in
            let side = bankSide(draft, beside: rivals.first.draft.text("expected_date") ?? "")
            let text = side.text.isEmpty ? "Bank transaction" : side.text
            return "\(text) · \(side.date) · \(side.amount)"
        }
        let picks = chosen[id] ?? [:]
        item.pairing = .init(
            entries: rivals.drafts.enumerated().map { index, draft in
                let row = scheduledSide(draft, beside: draft.text("posted_date") ?? "")
                let difference = picks[index].map { bank in
                    words(on: draft.text("account")).difference(
                        RowPair(scheduled: draft, bank: rivals.drafts[bank]))
                }
                return .init(
                    id: index, label: "Bank transaction for \(name(draft))",
                    row: "Scheduled \(row.date) · \(row.amount)", choices: choices,
                    chosen: picks[index], difference: difference?.text,
                    isLarge: difference?.isLarge ?? false)
            })
        let isComplete = picks.count == 2 && picks[0] != picks[1]
        item.buttons = [
            .init(
                action: .confirmBoth, title: "Confirm Both", isDefault: true,
                isEnabled: isComplete),
            .init(action: .reviewIndividually, title: "Review Matches Individually"),
        ]
        let rows = rivals.drafts.compactMap { draft -> (String, AttentionPlace)? in
            guard let account = account(draft.text("account"))?.id,
                let row = draft.text("expected_id")
            else { return nil }
            return (name(draft), .row(account: account, transaction: row))
        }
        item.place = rows.first?.1
        item.menu = rows.map { .init(action: .go($1), title: "Open \($0) in Register") }
        return item
    }

    /// `North Utility & North Electric`, or with their notes when both are of one name.
    private func title(_ rivals: Rivals) -> String {
        let labels = rivals.drafts.map { $0.text("label") ?? "Scheduled transaction" }
        if labels[0] != labels[1] { return "\(labels[0]) & \(labels[1])" }
        let notes = rivals.drafts.map { $0.text("note") ?? labels[0] }
        return notes[0] == notes[1] ? labels[0] : "\(labels[0]) · \(notes[0]) & \(notes[1])"
    }

    private func name(_ draft: JSONValue) -> String {
        let label = draft.text("label") ?? "Scheduled transaction"
        guard let note = draft.text("note"), note != label else { return label }
        return "\(label) · \(note)"
    }

    /// Asks which cards compete, once for each card that says it does.
    func lookUpCompetitors() {
        let cards = allCards.filter { $0.kind == "match" && $0.draft.text("reason") == "ambiguous" }
        let ids = Set(cards.map(\.id))
        competitors = competitors.filter { ids.contains($0.key) }
        for id in ids where competitors[id] == nil { lookUpCompetitor(id) }
    }

    func lookUpCompetitor(_ card: String) {
        competitors[card] = .loading
        Task { [weak self, client] in
            let read = await Result<Competitor?, PurserError>.reading {
                try await client.get(
                    .get("/matching/competing-proposal/\(card)"), as: Competitor?.self)
            }
            guard let self, let read, competitors[card] != nil else { return }
            competitors[card] = Self.taken(read, over: .loading)
            rebuild()
        }
    }

    /// A bank row is one entry's: choosing it for one takes it from the other, and leaves that one
    /// the other row.
    func choose(entry: Int, bank: Int, on item: String) {
        chosen[item] = [entry: bank, 1 - entry: 1 - bank]
        rebuild()
    }
}

extension Result where Failure == PurserError {
    /// What a call gave. Nil when it was cancelled.
    static func reading(
        isolation: isolated (any Actor)? = #isolation, _ call: () async throws -> Success
    ) async -> Self? {
        do { return .success(try await call()) } catch {
            return PurserError(thrown: error).map { .failure($0) }
        }
    }
}
