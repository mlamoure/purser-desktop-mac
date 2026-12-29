import Foundation

/// What the audit log shows: one of its views, and what is filtered in it.
public struct AuditFilter: Hashable, Sendable {
    public enum View: String, CaseIterable, Identifiable, Sendable {
        case sharing, changes, access, technical

        public var id: Self { self }
        public var title: String {
            ChoiceKind.auditCategory.words.first { $0.code == rawValue }?.words ?? rawValue
        }
    }

    /// The time it covers. The end of a period is when it was asked for.
    public enum Period: Hashable, Sendable {
        case last(days: Int)
        /// To the minute, both included.
        case between(Date, Date)
        /// Everything that is kept.
        case all

        public static let presets: [Period] = [.last(days: 1), .last(days: 7), .last(days: 30)]

        public func words(_ values: Values) -> String {
            switch self {
            case .last(days: 1): "Last 24 hours"
            case .last(let days): "Last \(days) days"
            case .between(let start, let end): "\(values.time(start)) to \(values.time(end))"
            case .all: "All retained entries"
            }
        }

        public var problem: String? {
            if case .between(let start, let end) = self, end < start {
                return "The end must be on or after the start."
            }
            return nil
        }
    }

    public var view = View.sharing
    public var period = Period.last(days: 7)
    public var integration: String?
    public var account: String?
    public var dataType: String?
    public var outcome: String?
    public var privacy: String?
    public var onlyExternal = false
    /// Only what belongs to one request.
    public var request: String?

    public init() {}

    /// Everything of one request: its entries may be changes, or older than a week.
    public static func related(to request: String) -> AuditFilter {
        var filter = AuditFilter()
        filter.view = .technical
        filter.period = .all
        filter.request = request
        return filter
    }

    /// Whether it only finds entries whose answers were recorded.
    public var needsEvidence: Bool {
        account != nil || dataType != nil || onlyExternal || privacy != nil
    }

    // MARK: Asking

    /// The filter's part of a request. The end is always given, so that a later page and an export
    /// cover what the first page did.
    func query(asOf now: Date) -> [(String, String)] {
        var query = [("view", view.rawValue)]
        switch period {
        case .last(let days):
            let start = now.addingTimeInterval(-Double(days) * 86_400)
            query += [("since", Self.stamp(start)), ("until", Self.stamp(now))]
        case .between(let start, let end):
            // To the minute's end: the person chose minutes.
            query += [
                ("since", Self.stamp(Self.minute(start))),
                ("until", Self.stamp(Self.minute(end).addingTimeInterval(59.999))),
            ]
        case .all: query.append(("until", Self.stamp(now)))
        }
        for (name, value) in [
            ("integration_id", integration), ("account_id", account), ("data_type", dataType),
            ("outcome", outcome), ("privacy", privacy), ("request_id", request),
        ] {
            if let value { query.append((name, value)) }
        }
        if onlyExternal { query.append(("extra", "true")) }
        return query
    }

    func page(asOf now: Date, after cursor: String?) -> APIRequest {
        .get(
            "/audit/activity",
            query: query(asOf: now) + [("limit", "\(Self.pageSize)")]
                + (cursor.map { [("cursor", $0)] } ?? []))
    }

    func export(asOf now: Date, as format: AuditExportFormat) -> APIRequest {
        .get("/audit/export", query: query(asOf: now) + [("format", format.rawValue)])
    }

    static let pageSize = 50

    private static func stamp(_ moment: Date) -> String { Timestamps().encode(moment) }

    private static func minute(_ moment: Date) -> Date {
        Date(timeIntervalSince1970: (moment.timeIntervalSince1970 / 60).rounded(.down) * 60)
    }

    // MARK: What is on

    public enum Token: Hashable, Sendable {
        case period, integration, account, dataType, outcome, privacy, external, request
    }

    /// What is filtered beyond the view and its usual week.
    public var tokens: [Token] {
        [
            period == AuditFilter().period || request != nil ? nil : .period,
            integration.map { _ in .integration }, account.map { _ in .account },
            dataType.map { _ in .dataType }, outcome.map { _ in .outcome },
            privacy.map { _ in .privacy }, onlyExternal ? .external : nil,
            request.map { _ in .request },
        ].compactMap(\.self)
    }

    public mutating func remove(_ token: Token) {
        switch token {
        case .period: period = AuditFilter().period
        case .integration: integration = nil
        case .account: account = nil
        case .dataType: dataType = nil
        case .outcome: outcome = nil
        case .privacy: privacy = nil
        case .external: onlyExternal = false
        case .request:
            request = nil
            period = AuditFilter().period
        }
    }

    public func words(_ token: Token, _ options: AuditOptions?, _ values: Values) -> String {
        switch token {
        case .period: period.words(values)
        case .integration:
            options?.integrations.first { $0.id == integration }?.name ?? integration ?? ""
        case .account: options?.accounts.first { $0.id == account }?.name ?? account ?? ""
        case .dataType: dataType ?? ""
        case .outcome: values.choice(.auditOutcome, outcome)
        case .privacy: values.choice(.auditPrivacy, privacy)
        case .external: "Included external identifiers"
        // Its full number is in the entries' technical details.
        case .request: "Related request: \(request?.prefix(8) ?? "")"
        }
    }

    /// The same view without any filter.
    public var reset: AuditFilter {
        var filter = AuditFilter()
        filter.view = view
        return filter
    }
}

public enum AuditExportFormat: String, CaseIterable, Identifiable, Sendable {
    case csv, json

    public var id: Self { self }
    public var title: String { rawValue.uppercased() }
    /// The server's name for the file.
    public var fileName: String { "purser-audit.\(rawValue)" }
}
