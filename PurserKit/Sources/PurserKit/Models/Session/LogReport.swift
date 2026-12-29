import Foundation
import OSLog

/// The text of Help › Copy Logs. Nothing is sent: the person pastes it where they choose.
public enum LogReport {
    /// The most log text it carries, newest last: enough for a bug, small enough to paste.
    static let limit = 256 * 1024

    /// What this run of the app logged, under a header that names versions only: never the
    /// server's address, the person or a figure.
    public static func collect(serverVersion: String?) async -> String {
        await collect(serverVersion: serverVersion, subsystem: "io.github.mlamoure.Purser")
    }

    static func collect(serverVersion: String?, subsystem: String) async -> String {
        let lines = await newest(within: .seconds(10)) { read(subsystem) }
        let system = ProcessInfo.processInfo.operatingSystemVersionString
        return text(
            app: AppVersion.current, server: serverVersion, system: system, lines: lines)
    }

    static func text(
        app: String, server: String?, system: String, lines: [String], limit: Int = limit
    ) -> String {
        var kept: [String] = []
        var size = 0
        for line in lines.reversed() {
            size += line.utf8.count + 1
            if size > limit { break }
            kept.append(line)
        }
        var parts = [
            "Purser for Mac \(app)", "Server: \(server ?? "not connected")", "macOS: \(system)", "",
        ]
        if lines.isEmpty { parts.append("(no logs yet)") }
        if kept.count < lines.count { parts.append("(older lines left out)") }
        // The app never logs a credential or an amount, and macOS keeps every text it is not told is
        // public out of the log. This is for the day one gets in by mistake.
        return (parts + kept.reversed().map(mask)).joined(separator: "\n") + "\n"
    }

    /// What `read` answers. macOS now and then does not hand out the log for a minute, and its call has
    /// no limit of its own, so it gets a thread that can be left behind.
    static func newest(
        within limit: Duration, _ read: @escaping @Sendable () -> [String]
    ) async -> [String] {
        let (answers, answer) = AsyncStream.makeStream(of: [String].self)
        Thread.detachNewThread { answer.yield(read()) }
        let end = Task {
            try await Task.sleep(for: limit)
            answer.yield(["The log could not be read: macOS did not answer."])
        }
        defer { end.cancel() }
        return await answers.first { _ in true } ?? []
    }

    private static func read(_ subsystem: String) -> [String] {
        do {
            let store = try OSLogStore(scope: .currentProcessIdentifier)
            let own = NSPredicate(format: "subsystem == %@", subsystem)
            return try store.getEntries(matching: own).compactMap { entry in
                guard let entry = entry as? OSLogEntryLog else { return nil }
                return "\(entry.date.ISO8601Format()) \(entry.category): \(entry.composedMessage)"
            }
        } catch {
            return ["The log could not be read: \(error.localizedDescription)"]
        }
    }

    /// Masks what follows `Bearer`, and the value of a token or code in a query, a form or JSON;
    /// Purser's own tokens wherever they stand; and what looks like an amount, a number with two
    /// decimals.
    static func mask(_ text: String) -> String {
        var text = text
        for (pattern, with) in [
            (
                #"(?<![\p{L}\p{N}_])(Bearer |(?:access_token|refresh_token|code_verifier|code)(?=[=:" ]*[=:])[=:" ]+)[^\s&",}]+"#,
                "$1[masked]"
            ),
            (#"\bpurser_[a-z]+_[A-Za-z0-9._~-]+"#, "[masked]"),
            // Neither part of a version nor a number that `%f` wrote with six decimals of zeros.
            (
                #"(?<![\p{L}\p{N}_.,])[-+−]?\p{Sc}?[-+−]?\d+(?:[,.’' \x{A0}\x{202F}]\d{3})*[.,]\d{2}(?:0{4})?(?![.,]?\d)"#,
                "[masked]"
            ),
        ] {
            text = text.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
        }
        return text
    }
}
