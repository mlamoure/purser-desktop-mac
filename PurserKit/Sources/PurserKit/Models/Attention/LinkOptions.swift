import Foundation
import Observation
import PurserAPI

/// What goes with a link: a rule for the next ones, and the earlier ones too.
public struct LinkOptions: Equatable, Sendable {
    public var makesRule = false
    public var linksEarlier = false
    /// Every pair the rule would link now, later ones included, which the call confirms.
    public var earlierCount = 0
}

/// The sheet of a possible transfer, or of a bank row and its split entry: whether this repeats,
/// and the rule that would link the next ones.
@MainActor @Observable public final class LinkModel {
    typealias Preview = Components.Schemas.LinkPreviewOut

    public private(set) var isChecking = true
    /// Why no rule could be drafted. The link itself can still be made.
    public private(set) var problem: String?
    public var linksEarlier = false
    /// The person's own answer; until there is one, the server's: on when it repeats.
    private var choice: Bool?
    private var preview: Preview?
    private var counted: Preview?

    @ObservationIgnored private let ids: [String]
    @ObservationIgnored private let client: PurserClient
    @ObservationIgnored private let words: AttentionWords

    init(ids: [String], client: PurserClient, words: AttentionWords) {
        self.ids = ids
        self.client = client
        self.words = words
    }

    public func read() async {
        isChecking = true
        problem = nil
        switch await read(counts: false) {
        case .success(let preview)?: self.preview = preview
        case .failure(let error)?:
            problem = "Could not draft a rule. \(ErrorWords(error).sentence)"
        case nil: return
        }
        isChecking = false
        await count()
    }

    private func read(counts: Bool) async -> Result<Preview, PurserError>? {
        let request = APIRequest.json(
            "POST", "/matching/link-preview",
            ["transaction_ids": .array(ids.map { .string($0) }), "counts": .bool(counts)])
        return await .reading { try await client.write(request).decode(Preview.self) }
    }

    /// A rule of the whole pair is counted only once its box is ticked.
    private func count() async {
        guard makesRule, isWholePair, counted == nil else { return }
        if case .success(let preview)? = await read(counts: true) { counted = preview }
    }

    private var isWholePair: Bool { preview?.rule != nil && preview?.earlier == nil }
    private var counts: Preview? { isWholePair ? counted : preview }
    private var later: Int { counts?.later ?? 0 }
    private var before: Int { max((counts?.earlier ?? 0) - later, 0) }

    /// There is a rule to make: one is drafted, and none covers the pair yet.
    public var offersRule: Bool { preview?.rule != nil && preview?.coveredBy == nil }

    public var makesRule: Bool {
        get { offersRule && (choice ?? preview?.repeats ?? false) }
        set {
            choice = newValue
            Task { await count() }
        }
    }

    /// The rule that links these already, or would.
    public var covered: String? {
        guard let rule = preview?.coveredBy else { return nil }
        let start =
            switch rule.state {
            case "active": "A rule already links these (its window may differ): "
            case "disabled": "A paused rule covers these: "
            default: "A draft rule covers these: "
            }
        return "\(start)\(rule.sentence ?? "")."
    }

    /// The lines under Link These Automatically.
    public var ruleLines: [String] {
        guard let preview, let rule = preview.rule else { return [] }
        let start = preview.start.map { " (from \(words.day($0)))" } ?? ""
        var lines = ["\(rule.sentence)\(start)."]
        if preview.repeats, let reason = words.repeats(preview.reason) { lines.append(reason) }
        if makesRule, later > 0 {
            let pairs = words.values.count(later, "later pair", "later pairs")
            lines.append(
                "It also covers \(pairs), "
                    + (preview.automatic
                        ? "which the next sync links."
                        : "which are offered to you as cards (your matching option is Recommend)."))
        }
        return lines
    }

    /// `Also link the 3 earlier ones (and the 2 later ones) now`. Nil when there are none.
    public var earlierTitle: String? {
        guard makesRule, before > 0 else { return nil }
        let earlier = words.values.count(before, "earlier one", "earlier ones")
        let after = words.values.count(later, "later one", "later ones")
        return "Also link the \(earlier)\(later > 0 ? " (and the \(after))" : "") now"
    }

    public var options: LinkOptions {
        let earlier = earlierTitle != nil && linksEarlier
        return LinkOptions(
            makesRule: makesRule, linksEarlier: earlier,
            earlierCount: earlier ? counts?.earlier ?? 0 : 0)
    }
}

extension AttentionModel {
    /// The link sheet's model for an item. Nil when it is no longer there to link.
    public func linkModel(_ id: String) -> LinkModel? {
        guard let card = card(id) else { return nil }
        let draft = card.draft
        let ids =
            card.kind == "transfer_pair"
            ? [draft.text("outgoing_id"), draft.text("incoming_id")].compactMap(\.self)
            : [draft.text("split_transaction_id")].compactMap(\.self)
                + draft.list("rows").compactMap { $0.text("id") }
        return LinkModel(ids: ids, client: client, words: words())
    }
}
