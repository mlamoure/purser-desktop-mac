import PurserKit
import SwiftUI

/// A row's tags in full, where it came from and what was changed since: Space or ⌘I on a row.
struct HistoryPopover: View {
    let words: RegisterRowWords
    let id: String
    let client: PurserClient
    let values: Values

    @State private var first: TransactionHistory?
    @State private var older: [TransactionHistory] = []
    @State private var problem: String?
    @State private var olderProblem: String?
    @State private var isLoading = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                details
                Text("History").font(.headline).accessibilityAddTraits(.isHeader)
                if let first {
                    history(first)
                } else if let problem {
                    ProblemText(problem)
                    Button("Try Again") { Task { await load() } }.controlSize(.small)
                } else {
                    ProgressView().controlSize(.small).accessibilityLabel("Loading")
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollsWithKeys()
        .frame(width: 360)
        .frame(minHeight: 160, maxHeight: 420)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
        .task { await load() }
        .accessibilityIdentifier("account.history")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(words.name).font(.title3.weight(.semibold))
                Spacer()
                Text(words.amount).monospacedDigit().fixedSize()
            }
            ForEach(
                [words.secondLine, words.mark?.words, words.was].compactMap(\.self), id: \.self
            ) { Text($0).foregroundStyle(.secondary) }
            if let schedule = words.schedule {
                Label("\(schedule.title). \(schedule.why)", systemImage: "calendar")
            }
            ForEach(words.tags, id: \.self) { tag in
                VStack(alignment: .leading, spacing: 1) {
                    Text(tag.label)
                    if !tag.why.isEmpty {
                        Text(tag.why).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder private func history(_ first: TransactionHistory) -> some View {
        let origin = first.origin(values)
        step(origin.who, detail: [origin.how, origin.text], when: origin.when, by: nil)
        let steps = ([first] + older).flatMap { $0.steps(values) }
        if steps.isEmpty {
            Text(first.noChanges).foregroundStyle(.secondary)
        } else {
            ForEach(Array(steps.enumerated()), id: \.offset) { _, change in
                step(
                    change.label, detail: [change.detail], when: change.when, by: change.by,
                    request: change.auditRequest)
            }
        }
        if let olderProblem { ProblemText(olderProblem) }
        if (older.last ?? first).nextCursor != nil {
            Button(isLoading ? "Loading…" : "Show Older Changes") { Task { await loadOlder() } }
                .disabled(isLoading)
                .controlSize(.small)
        }
        if let note = first.retentionNote {
            Text(note).font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private func step(
        _ title: String, detail: [String?], when: String?, by: String?, request: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                ForEach(detail.compactMap(\.self), id: \.self) { Text($0).font(.subheadline) }
                Text([by, when].compactMap(\.self).joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .readAsOneText()
            if let request {
                Button("Audit Log") { SettingsRegistry.open("security", request) }
                    .buttonStyle(.link)
                    .font(.subheadline)
                    .help("This change in the audit log, with everything of the same request")
                    .accessibilityLabel("Audit Log: \(title)")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func load() async {
        problem = nil
        do {
            first = try await client.get(
                TransactionHistory.request(id), as: TransactionHistory.self)
        } catch is CancellationError {
        } catch { problem = "The history did not load. \(ErrorWords(error).sentence)" }
    }

    private func loadOlder() async {
        guard !isLoading, let cursor = (older.last ?? first)?.nextCursor else { return }
        isLoading = true
        olderProblem = nil
        defer { isLoading = false }
        do {
            older.append(
                try await client.get(
                    TransactionHistory.request(id, after: cursor), as: TransactionHistory.self))
        } catch { olderProblem = "The older changes did not load." }
    }
}
