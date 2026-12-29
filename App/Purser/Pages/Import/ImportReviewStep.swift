import PurserKit
import SwiftUI

/// Review: what the import will do, from the server's count of exactly what will be sent.
struct ImportReviewStep: View {
    let flow: ImportFlow
    let accounts: TableController<ImportReview.AccountLine>

    var body: some View {
        ImportScroll {
            ImportDoubtNotice(flow: flow)
            if let sentence = flow.importRefusal ?? flow.choiceRefusal {
                ImportNotice(
                    tone: .failure, title: "Purser refused this import", text: sentence)
            }
            if let failure = flow.countFailure {
                ImportNotice(
                    tone: .failure, title: "Purser could not count this", text: failure.sentence,
                    detail: failure.details)
            }
            ForEach(flow.holds) { hold in
                ImportNotice(
                    tone: .warning, title: "Decide this before the import", text: hold.sentence
                ) {
                    Button("Go to \(hold.step.title)") { flow.go(to: hold.step) }
                }
            }
            if flow.isNothingNew {
                ImportNotice(
                    tone: .done, title: "Nothing new in this file", text: flow.nothingNewWords)
            } else if let review = flow.review {
                counted(review)
            }
        }
        .disabled(flow.isLocked && flow.doubt == nil)
    }

    @ViewBuilder private func counted(_ review: ImportReview) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(review.title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            if let subtitle = review.subtitle { Text(subtitle).foregroundStyle(.secondary) }
        }
        .fixedSize(horizontal: false, vertical: true)
        if !review.figures.isEmpty {
            HStack(alignment: .top, spacing: 28) {
                ForEach(review.figures) { figure in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(figure.value).font(.title2.weight(.semibold).monospacedDigit())
                        Text(figure.label).font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        ForEach(review.notices) { notice in
            ImportNotice(tone: .warning, title: notice.title, text: notice.text) {
                Button(notice.button) { flow.follow(notice) }.disabled(flow.isLocked)
            }
        }
        VStack(alignment: .leading, spacing: 8) {
            ForEach(review.lines) { ImportLine(text: $0.text, isDone: $0.isDone) }
            if let uncleared = review.uncleared { rule(uncleared) }
        }
        ImportDisclosure(title: "Per account") {
            ImportList(table: accounts, rows: review.accounts)
        }
    }

    private func rule(_ uncleared: ImportReview.Uncleared) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ImportLine(text: uncleared.sentence, isDone: false)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Toggle(
                        uncleared.checkbox,
                        isOn: Binding {
                            flow.request.uncleared != nil
                        } set: {
                            flow.setPostsUncleared($0)
                        }
                    )
                    .fixedSize()
                    if let day = flow.request.uncleared?.before {
                        DateFieldView(
                            value: Binding {
                                day
                            } set: {
                                flow.setUnclearedDay($0)
                            }, today: flow.today ?? day
                        )
                        .disabled(flow.today == nil)
                        .environment(
                            \.formField,
                            FormFieldName(
                                id: "uncleared", label: "Post uncleared rows dated before"))
                    }
                    Text(uncleared.after)
                }
                if let newer = uncleared.newer {
                    Text(newer).font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.leading, 24)
            .disabled(flow.isLocked)
        }
    }
}

/// One sentence of Review, with a sign: something done already, or something to know.
struct ImportLine: View {
    let text: String
    let isDone: Bool

    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: isDone ? "checkmark.circle" : "info.circle")
                .foregroundStyle(isDone ? Color(nsColor: .readableGreen) : .secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// An import whose answer was lost: what is being asked, and what the server said since. Nothing
/// here sends the import.
struct ImportDoubtNotice: View {
    let flow: ImportFlow

    var body: some View {
        switch flow.doubt {
        case .checking:
            ImportNotice(
                tone: .warning, title: "The connection dropped",
                text: "The import may have gone in. Purser is being asked what it has, and nothing "
                    + "is sent again meanwhile."
            ) {
                ProgressView().controlSize(.small).accessibilityLabel("Checking")
            }
        case .unknown(let words):
            ImportNotice(
                tone: .warning, title: "Purser could not say whether the import went in",
                text: "Check again before anything else: the import finishes on the server even "
                    + "when the connection is gone.", detail: words.sentence
            ) {
                Button("Check Again") { flow.checkAgain() }
            }
        case .absent:
            ImportNotice(
                tone: .warning, title: "The import is not in Purser",
                text: "The connection dropped, and Purser has nothing new from this file so far. A "
                    + "large import can still be running for some minutes. Importing again first "
                    + "asks Purser once more whether it went in.",
                detail: flow.loss?.sentence
            ) {
                Button("Check Again") { flow.checkAgain() }
            }
        case nil: EmptyView()
        }
    }
}
