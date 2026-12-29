import Foundation

/// A file the server or this Mac cannot read: what is wrong, and what to do.
public struct ImportProblem: Hashable, Sendable {
    public let title: String
    public let advice: String
    /// The server's own text.
    public let detail: String?

    init(_ title: String, _ advice: String = "", detail: String? = nil) {
        self.title = title
        self.advice = advice
        self.detail = detail.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// What a refused file means, from the answer's status and code.
    init(_ error: any Error, kind: ImportKind?) {
        guard case .refused(let status, let code, let message, _, _) = error as? PurserError else {
            let words = ErrorWords(error)
            self.init("Purser could not read the file", words.sentence, detail: words.details)
            return
        }
        if ErrorWords(error).signInAgain {
            self.init("Purser could not read the file", ErrorWords(error).sentence)
            return
        }
        if status == 413 {
            self = Self.tooLarge(message, kind: kind)
            return
        }
        switch code ?? (status == 503 ? "unavailable" : nil) {
        case "in_use":
            self.init(
                "Quicken still has this file open",
                "Purser reads a file only when Quicken has finished writing it. Quit Quicken, copy "
                    + "the .quicken file again, and choose the copy.", detail: message)
        case "not_quicken", "not_a_database":
            self.init(
                "This is not a Quicken for Mac data file",
                "Choose your .quicken file, the file named data inside it, or a QIF or CSV file.",
                detail: message)
        case "unsupported_schema":
            self.init(
                "This Quicken version's file is not one Purser can read yet", detail: message)
        case "damaged":
            self.init(
                "The file is damaged",
                "Open it in Quicken, use File › Validate, quit, and try again.", detail: message)
        case "too_large":
            self.init(
                "Reading this file needs more memory or time than this Purser allows",
                "Import it with purser import-quicken on the machine Purser runs on.",
                detail: message)
        case "unavailable":
            self.init("Purser could not start reading the file", "Try again in a minute.")
        default:
            self.init(
                "This file cannot be imported as it is",
                detail: message.isEmpty ? "The server answered \(status)." : message)
        }
    }

    private static func tooLarge(_ message: String, kind: ImportKind?) -> ImportProblem {
        let limit = message.firstMatch(of: /limit is (\d+) bytes/).flatMap { Int($0.1) }
        let size = limit.map { "The limit is \(ImportWords.size($0)). " } ?? ""
        let advice =
            kind == .quicken
            ? "Import it on the machine Purser runs on with purser import-quicken, or ask whoever "
                + "runs Purser to raise PURSER_QUICKEN_MAX_FILE_BYTES."
            : "Export a shorter range of dates or one account at a time, or ask whoever runs "
                + "Purser to raise PURSER_MAX_REQUEST_BYTES."
        return ImportProblem("This file is larger than this Purser accepts", size + advice)
    }
}

/// What an import says, in the web's words.
public enum ImportWords {
    public static let safeAgain =
        "Importing the same file again is always safe: rows already in Purser are skipped."
    public static let quickenQuestion =
        "Moving from Quicken for Mac? Here is how to find the data file"
    public static let quickenSteps = [
        "Quit Quicken. A file Quicken has open can be read half-written.",
        "Choose your .quicken file, or drop it on this window. Nothing in it is changed.",
        "If you have only the data file from inside it, choose that one. It is usually tens of "
            + "megabytes.",
    ]
    public static let quickenNote =
        "Quicken for Mac has no QIF export, and its CSV export loses transfers and split lines; "
        + "the data file has everything."
    public static let adminHoldings =
        "Only an admin can create accounts whose holdings are entered by hand. You can send one "
        + "into an existing brokerage account whose holdings Purser tracks, leave it out, or ask "
        + "an admin to run the import."
    public static let accountTypes = [
        "checking", "savings", "cash", "brokerage", "property", "credit_card", "loan",
    ]

    /// The columns of a CSV file that have a meaning.
    public static let columns: [(field: String, isRequired: Bool)] = [
        ("date", true), ("amount", true), ("payee", true), ("memo", false), ("category", false),
        ("account", false), ("cleared", false), ("scheduled", false),
    ]

    /// `18 KB`, `64.2 MB`, as a file browser has it.
    static func size(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        // In tenths of the unit, so that no fraction is ever held.
        var (unit, divisor) = (0, 1024)
        let units = ["KB", "MB", "GB"]
        while unit < units.count - 1, bytes / divisor >= 1024 {
            unit += 1
            divisor *= 1024
        }
        let tenths = (bytes * 10 + divisor / 2) / divisor
        if unit == 0 || tenths >= 1000 { return "\((tenths + 5) / 10) \(units[unit])" }
        let rest = tenths % 10
        return "\(tenths / 10)\(rest == 0 ? "" : ".\(rest)") \(units[unit])"
    }

    /// The placeholder the server has for a file that names no account is no name to show.
    static func plain(_ sentence: String) -> String {
        sentence.replacingOccurrences(
            of: "'\(ImportAccount.unnamed)'", with: "the file's account")
    }

    /// `A, B, C, D, E and 3 more`
    static func list(_ names: [String], _ values: Values) -> String {
        guard names.count > 5 else { return names.joined(separator: ", ") }
        let more = values.number(names.count - 5)
        return names.prefix(5).joined(separator: ", ") + " and \(more) more"
    }
}

extension Values {
    /// `46,912`
    public func number(_ count: Int) -> String {
        count.formatted(IntegerFormatStyle<Int>(locale: locale))
    }

    /// `1 account`, `3 accounts`
    public func count(_ number: Int, _ one: String) -> String { count(number, one, one + "s") }

    /// A category's path as names: `Expenses › Auto › Fuel`.
    func path(_ path: String, _ names: PathNames) -> String {
        let parts = path.split(separator: ".")
        return parts.indices.map { names.name(parts[...$0].joined(separator: ".")) }
            .joined(separator: " › ")
    }
}
