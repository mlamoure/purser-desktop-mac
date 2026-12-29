import PurserKit
import SwiftUI

/// What the chart's forecast expects, entry by entry, with how sure each is. It reads the chart's
/// own request, so it lists exactly what the chart draws.
struct EstimateSheet: View {
    let request: ChartRequest
    let session: AppSession

    @State private var details: Result<EstimateDetails, PurserError>?
    @State private var watch: Watch?
    @State private var changing: Change?
    @Environment(\.sheet) private var sheet

    private struct Change: Identifiable {
        let id: Int
        let item: EstimateDetails.Item
        let slot: EstimateDetails.Slot
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Upcoming and Estimate Details").font(.headline)
                .accessibilityAddTraits(.isHeader)
                .sheetName("Upcoming and Estimate Details")
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                Spacer()
                Button("Done") { sheet?.close() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560, height: 460)
        .environment(\.values, session.values)
        .onAppear {
            watch = session.reads?.watch(request.request, as: EstimateDetails.self) { details = $0 }
        }
        .onDisappear { watch = nil }
        .sheet(item: $changing) { change in
            EvidenceForm(
                item: change.item, slot: change.slot, chart: request.request.path, session: session
            )
            .environment(\.values, session.values)
        }
    }

    @ViewBuilder private var content: some View {
        switch details {
        case .success(let details):
            let items = details.items(session.values)
            if items.isEmpty {
                Text("Nothing is planned on this account.").foregroundStyle(.secondary)
            } else {
                List(items) { item in row(item) }.listStyle(.bordered)
                    .accessibilityIdentifier("account.estimates.list")
            }
        case .failure(let error):
            FailureView(words: ErrorWords(error))
        case nil: ProgressView().controlSize(.small)
        }
    }

    private func row(_ item: EstimateDetails.Item) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(item.day).foregroundStyle(.secondary).monospacedDigit()
                Text(item.name).lineLimit(1)
                Spacer(minLength: 10)
                Text(item.amount).monospacedDigit().fixedSize()
            }
            Text(([item.calculation, item.certainty].compactMap(\.self)).joined(separator: " · "))
                .font(.subheadline).foregroundStyle(.secondary)
            ForEach(item.evidence, id: \.self) {
                Text($0).font(.subheadline).foregroundStyle(.secondary)
            }
            if let slot = item.slot, session.person?.canWrite != false {
                Button("Update Evidence…") {
                    changing = Change(id: item.id, item: item, slot: slot)
                }
                .controlSize(.small)
                .accessibilityLabel("Update evidence for \(item.name), \(item.day)")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 3)
    }
}

/// How sure one amount or date is, and why.
private struct EvidenceForm: View {
    let item: EstimateDetails.Item
    let slot: EstimateDetails.Slot
    /// The path of the read that has them.
    let chart: String
    let session: AppSession
    @State private var evidence: OccurrenceEvidence

    init(
        item: EstimateDetails.Item, slot: EstimateDetails.Slot, chart: String, session: AppSession
    ) {
        self.item = item
        self.slot = slot
        self.chart = chart
        self.session = session
        _evidence = State(initialValue: OccurrenceEvidence(asOf: session.today))
    }

    private struct Incomplete: LocalizedError {
        var errorDescription: String? {
            "Evidence needs 1 to \(OccurrenceEvidence.longestNote) characters."
        }
    }

    var body: some View {
        FormSheet(
            title: "Update Evidence for \(item.name), \(item.day)", action: "Save Evidence",
            field: { $0 is Incomplete ? "note" : nil }, save: save
        ) {
            FormRow("Dimension", field: "dimension") {
                Picker("Dimension", selection: $evidence.dimension) {
                    Text("Amount").tag(OccurrenceEvidence.Dimension.amount)
                    Text("Date").tag(OccurrenceEvidence.Dimension.date)
                }
                .labelsHidden().fixedSize()
            }
            FormRow("Certainty", field: "state") { choices(.evidenceState, $evidence.state) }
            FormRow("Source", field: "source") { choices(.evidenceSource, $evidence.source) }
            if let today = session.today, let day = Binding($evidence.asOf) {
                FormRow("As of", field: "as_of") { DateFieldView(value: day, today: today) }
            }
            FormRow("Evidence", field: "note") {
                TextField("Evidence", text: $evidence.note, axis: .vertical)
                    .labelsHidden().lineLimit(2...4)
            }
            Text(OccurrenceEvidence.explanation)
                .font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 440)
    }

    private func choices(_ choice: ChoiceKind, _ value: Binding<String>) -> some View {
        Picker("", selection: value) {
            ForEach(choice.words, id: \.code) { Text($0.words).tag($0.code) }
        }
        .labelsHidden().fixedSize()
    }

    private func save() async throws {
        guard let request = evidence.request(for: slot), let client = session.client else {
            throw Incomplete()
        }
        _ = try await client.write(request)
        // The page's chart and this list are one read.
        session.reads?.refresh(chart)
    }
}
