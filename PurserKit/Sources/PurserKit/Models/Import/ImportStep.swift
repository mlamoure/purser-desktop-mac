import Foundation
import Observation

/// The steps of an import, in their order. A file passes by those it has nothing to decide in.
public enum ImportStep: Int, CaseIterable, Sendable, Identifiable {
    case file, accounts, categories, investments, review

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .file: "File"
        case .accounts: "Accounts"
        case .categories: "Categories"
        case .investments: "Investments"
        case .review: "Review"
        }
    }

    /// Categories only when the file has any, Investments only when a Quicken file's investment
    /// accounts have a history.
    static func of(_ preview: ImportPreview?) -> [ImportStep] {
        allCases.filter { step in
            switch step {
            case .categories: preview.map { !$0.categoryDetails.isEmpty } ?? true
            case .investments: preview.map { !$0.investmentAccounts.isEmpty } ?? false
            default: true
            }
        }
    }
}

/// Something that must be decided before the import, or the server would refuse it.
public struct ImportHold: Hashable, Sendable, Identifiable {
    public let sentence: String
    public let step: ImportStep
    public var id: String { sentence }
}

/// How the last answer to the import itself was lost, and what a look at the server said since.
public enum ImportDoubt: Hashable, Sendable {
    /// Purser is being asked whether the import went in.
    case checking
    /// It could not say.
    case unknown(ErrorWords)
    /// It has nothing of the import, also after a while.
    case absent
}

/// The imports of a session that are on their way. One runs at a time, and a count from before it
/// ended says nothing of what the next one would do.
@MainActor @Observable final class ImportRuns {
    private(set) var isRunning = false
    /// How many have ended.
    private(set) var ended = 0

    func begin() { isRunning = true }

    func end() {
        isRunning = false
        ended += 1
    }
}

/// What became of an import.
public enum ImportOutcome: Hashable, Sendable {
    case report(ImportReport)
    /// The server's answer was lost, and Purser has every transaction of the file.
    case landed([ImportReview.AccountLine])
}
