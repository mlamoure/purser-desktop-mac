import AppKit
import PurserKit
import SwiftUI

/// What came of the last events that were sent to a webhook.
@MainActor @Observable final class DeliveriesPane {
    let webhook: Webhook
    @ObservationIgnored let table: PaneTable<WebhookDelivery>
    private(set) var deliveries: [WebhookDelivery]?
    private(set) var problem: ErrorWords?
    @ObservationIgnored private let model: EventsModel
    @ObservationIgnored private var watch: Watch?

    init(_ webhook: Webhook, model: EventsModel, session: AppSession) {
        self.webhook = webhook
        self.model = model
        var last = TableColumn<WebhookDelivery>("last", "Last Attempt", kind: .date) {
            CellContent(
                $0.lastAttempt.map { session.values.time($0, now: Date()) } ?? "not yet",
                copyText: $0.lastAttempt?.ISO8601Format() ?? "")
        }
        last.width = 140
        table = PaneTable(
            name: "deliveries", label: "Recent Deliveries", defaults: session.preferences,
            columns: [
                TableColumn("status", "Status") {
                    CellContent($0.state, color: $0.isFailure ? .readableRed : nil)
                },
                TableColumn("answer", "Answer") { CellContent($0.answer) },
                TableColumn("attempts", "Attempts") { CellContent($0.attempts.formatted()) },
                last,
            ], words: ("delivery", "deliveries"), empty: EventWords.noDeliveries)
    }

    func start() {
        watch = model.deliveries(of: webhook) { [weak self] in
            switch $0 {
            case .success(let deliveries):
                self?.deliveries = deliveries
                self?.problem = nil
            case .failure(let error): self?.problem = ErrorWords(error)
            }
        }
    }

    func stop() { watch = nil }
}

struct DeliveriesSheet: View {
    let pane: DeliveriesPane
    @Environment(\.sheet) private var sheet

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recent Deliveries").font(.headline).accessibilityAddTraits(.isHeader)
                .sheetName("Recent Deliveries")
            Text(verbatim: pane.webhook.url).foregroundStyle(.secondary).textSelection(.enabled)
            PaneTableView(
                table: pane.table, rows: pane.deliveries, problem: pane.problem, height: 240)
            HStack {
                Spacer()
                Button("Done") { sheet?.close() }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("deliveries.done")
            }
        }
        .padding(20)
        .frame(width: 560)
        .background { Button("") { sheet?.close() }.keyboardShortcut(.cancelAction).hidden() }
        .onAppear {
            pane.start()
            // Return is Done. A table that has the keyboard keeps it, so it does not start there.
            Task { sheet?.window?.makeFirstResponder(nil) }
        }
        .onDisappear(perform: pane.stop)
    }
}
