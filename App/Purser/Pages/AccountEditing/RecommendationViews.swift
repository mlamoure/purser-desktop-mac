import AppKit
import PurserKit
import SwiftUI

/// The Category cell of a row that Purser recommends something for: its category, and the chip.
@MainActor
final class RecommendationChip: NSView {
    private let words = NSTextField(labelWithString: "")
    private let button: NSButton
    private let open: () -> Void

    /// `category` is nil on a row that has none yet: the chip then has the cell to itself.
    init(
        _ recommendation: Recommendation, category: String?, spoken: String,
        open: @escaping () -> Void
    ) {
        self.open = open
        button = NSButton(
            title: category == nil ? recommendation.label : recommendation.shortLabel, target: nil,
            action: nil)
        super.init(frame: .zero)
        button.bezelStyle = .badge
        button.controlSize = .small
        button.refusesFirstResponder = true
        button.target = self
        button.action = #selector(clicked)
        button.toolTip = recommendation.label
        button.setAccessibilityLabel(spoken)
        words.stringValue = category ?? ""
        words.isHidden = category == nil
        words.lineBreakMode = .byTruncatingTail
        addSubview(words)
        addSubview(button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    @objc private func clicked() { open() }

    override func layout() {
        super.layout()
        let size = button.fittingSize
        let width = min(size.width, bounds.width - 2)
        let text = words.fittingSize
        // The chip is never cut off; the category gives way.
        let room = words.isHidden ? 0 : min(text.width, max(0, bounds.width - width - 8))
        words.frame = NSRect(
            x: 2, y: (bounds.height - text.height) / 2, width: room, height: text.height)
        button.frame = NSRect(
            x: words.isHidden ? 1 : words.frame.maxX + 5, y: (bounds.height - size.height) / 2,
            width: width, height: size.height)
    }
}

extension Recommendation {
    /// Beside a category there is room for one word.
    fileprivate var shortLabel: String {
        switch self {
        case .match: "Match"
        case .transfer: "Transfer"
        case .split: "Split"
        }
    }

    static let notATransfer = "Not a Transfer"
}

/// A recommendation's figures, and its buttons.
struct RecommendationPopover: View {
    enum Choice { case accept, editFirst, snooze, reject, never }

    let recommendations: [Recommendation]
    let row: RegisterTransaction
    let context: RegisterContext
    let canWrite: Bool
    let act: (Recommendation, Choice) async throws -> Void

    @State private var isRunning = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(recommendations, id: \.self) { recommendation in
                if recommendation != recommendations.first { Divider() }
                section(recommendation)
            }
            if let problem { ProblemText(problem).announces(problem) }
        }
        .padding(16)
        .frame(width: 380, alignment: .leading)
        .accessibilityIdentifier("account.recommendation")
    }

    private func section(_ recommendation: Recommendation) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            RecommendationCardView(
                card: RecommendationCard(recommendation, of: row, in: context), context: context)
            if canWrite { buttons(recommendation) }
        }
    }

    private func buttons(_ recommendation: Recommendation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                let accept = Button(recommendation.accept) { run(recommendation, .accept) }
                // Return runs the first; with several there would be a doubt.
                if recommendations.count == 1 {
                    accept.keyboardShortcut(.defaultAction)
                } else {
                    accept
                }
                switch recommendation {
                case .match: Button(recommendation.reject) { run(recommendation, .reject) }
                case .transfer:
                    Button(recommendation.reject) { run(recommendation, .reject) }
                        .help(Recommendation.notATransferHelp)
                case .split:
                    Button("Edit First…") { run(recommendation, .editFirst) }
                    Button("Snooze 30 Days") { run(recommendation, .snooze) }
                }
            }
            if case .split = recommendation {
                HStack {
                    Button(recommendation.reject) { run(recommendation, .reject) }
                    Button("Never for This Payee…") { run(recommendation, .never) }
                        .help(Recommendation.neverHelp)
                }
            }
        }
        .controlSize(.regular)
        .disabled(isRunning)
    }

    private func run(_ recommendation: Recommendation, _ choice: Choice) {
        guard !isRunning else { return }
        isRunning = true
        problem = nil
        Task {
            defer { isRunning = false }
            do { try await act(recommendation, choice) } catch is CancellationError {
            } catch { problem = ErrorWords(error).sentence }
        }
    }
}

private struct RecommendationCardView: View {
    let card: RecommendationCard
    let context: RegisterContext

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(card.title).font(.headline).accessibilityAddTraits(.isHeader)
                if let subtitle = card.subtitle {
                    Text(subtitle)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            ForEach(card.figures, id: \.self) { figure in
                line(figure.label, figure.value, spoken: figure.spoken)
            }
            if let lines = card.lines { self.lines(lines) }
        }
    }

    @ViewBuilder private func lines(_ lines: SplitCard) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let title = card.linesTitle {
                HStack {
                    Text(title).fontWeight(.medium)
                    if card.asksFirst {
                        Text(RecommendationCard.asksFirstWords).foregroundStyle(.secondary)
                    }
                }
                .font(.subheadline)
            }
            ForEach(lines.groups, id: \.kind) { group in
                if lines.groups.count > 1 {
                    line(group.kind.rawValue, money(group.subtotal), spoken: spoken(group.subtotal))
                        .foregroundStyle(.secondary)
                        .font(.subheadline)
                }
                ForEach(group.lines, id: \.self) { item in
                    line(
                        item.name + (item.share.map { " · \(context.values.percent($0))" } ?? ""),
                        money(item.amount),
                        spoken: spoken(item.amount))
                    if let change = item.change { quiet(words(change)) }
                }
            }
            if let left = card.left { line("Left to place", money(left), spoken: spoken(left)) }
            Divider()
            line(
                card.totalLabel ?? lines.totalLabel, money(lines.total), spoken: spoken(lines.total)
            )
            .fontWeight(.medium)
        }
    }

    private func words(_ change: SplitCard.Change) -> String {
        guard let scheduled = change.scheduled else { return "added line" }
        return "difference \(money(change.difference)), scheduled \(money(scheduled))"
    }

    private func quiet(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(.secondary)
    }

    private func line(_ label: String, _ value: String, spoken: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Text(value).monospacedDigit().multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(spoken)")
    }

    private func money(_ amount: Money?) -> String {
        context.values.money(amount, currency: context.currency, sign: .always)
    }

    private func spoken(_ amount: Money?) -> String {
        context.values.spokenMoney(amount, currency: context.currency, sign: .always)
    }
}

/// What a change came to, where the row does not show it.
struct NoticePopover: View {
    let words: String

    var body: some View {
        Text(words)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .padding(16)
            .frame(width: 320, alignment: .leading)
            .accessibilityIdentifier("account.notice")
    }
}

/// Why a row's category is not the person's to pick, with the one thing that changes it.
struct LockPopover: View {
    let lock: CategoryLock
    let action: (title: String, run: () -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(lock.name, systemImage: "lock.fill")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text(lock.reason).fixedSize(horizontal: false, vertical: true)
            Text(lock.correction)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let action { Button(action.title, action: action.run) }
        }
        .padding(16)
        .frame(width: 340, alignment: .leading)
        .accessibilityIdentifier("account.lock")
    }
}

/// After a match: whether the bank's words should pay the schedule's next occurrences too.
struct BankTextPopover: View {
    @State var text: String
    let add: (String) async throws -> Void
    let close: () -> Void
    @State private var isRunning = false
    @State private var problem: String?

    private var typed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(RegisterEditor.BankTextQuestion.title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            TextField("", text: $text.limited(to: RegisterEditor.BankTextQuestion.longest))
                .accessibilityLabel("Bank text")
                .textFieldStyle(.roundedBorder)
            if let problem { ProblemText(problem).announces(problem) }
            HStack {
                Spacer()
                // The second press of the Return that matched must not change the schedule.
                Button("No Thanks", action: close).keyboardShortcut(.defaultAction)
                Button("Add", action: submit).disabled(typed.isEmpty)
            }
            .disabled(isRunning)
        }
        .background { Button("", action: close).keyboardShortcut(.cancelAction).hidden() }
        .padding(16)
        .frame(width: 340, alignment: .leading)
        .accessibilityIdentifier("account.bankText")
    }

    private func submit() {
        guard !isRunning else { return }
        isRunning = true
        problem = nil
        Task {
            defer { isRunning = false }
            do { try await add(typed) } catch is CancellationError {
            } catch { problem = ErrorWords(error).sentence }
        }
    }
}
