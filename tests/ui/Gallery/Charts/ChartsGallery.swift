import AppKit
import PurserKit
import SwiftUI

/// The server's four charts, and the balance chart in each of its states.
final class ChartsGallery: NSViewController {
    override func loadView() {
        // The tabs give the window their title.
        title = "Purser Gallery"
        view = NSHostingView(rootView: ChartsGalleryView())
        // The tabs do not pass on the smallest size SwiftUI asks for.
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(greaterThanOrEqualToConstant: 840),
            view.heightAnchor.constraint(greaterThanOrEqualToConstant: 480),
        ])
    }
}

private enum Sample: String, CaseIterable, Identifiable {
    case balance = "Balance"
    case card = "Card"
    case brokerage = "Brokerage"
    case netWorth = "Net Worth"
    case spending = "Spending"
    case budget = "Budget"
    case minimum = "Minimum"
    case failing = "No Forecast"
    case empty = "Empty"

    var id: Self { self }

    var request: ChartRequest {
        switch self {
        case .balance:
            .balance(
                account: "9e255631-51e4-429f-9095-87041f57c45f", history: "3m", forecast: 30)
        case .card:
            .balance(
                account: "3f1563fe-43f0-46b9-92cd-e05966875572", history: "3m", forecast: 30)
        case .brokerage:
            .balance(
                account: "19e8165c-eaee-43a2-b269-8cd340abe90a", history: "3m", forecast: nil)
        case .netWorth: .netWorth(range: nil)
        case .spending: .spendingThisMonth(today: LedgerDay("2026-12-26")!)
        case .budget: .budget(id: "active", period: nil)
        case .minimum: .balance(account: ChartSamples.minimum, history: "3m", forecast: 30)
        case .failing: .balance(account: ChartSamples.failing, history: "3m", forecast: 30)
        case .empty: .balance(account: ChartSamples.empty, history: "3m", forecast: 30)
        }
    }
}

private struct ChartsGalleryView: View {
    @State private var sample =
        Sample(
            rawValue: UserDefaults.standard.string(forKey: "GalleryChart") ?? "") ?? .balance
    @State private var request = Sample.balance.request
    @State private var isCompact = false
    @State private var opened = "nothing"
    @State private var reads = Reads(backend: ChartSamples.backend(), socket: nil)

    @Environment(\.values) private var values

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 20) {
                    Picker("Chart", selection: $sample) {
                        ForEach(Sample.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .fixedSize()
                    Toggle("Compact", isOn: $isCompact)
                    Spacer()
                    Text(
                        "Asked \(request.request.query.map { $0.value ?? "" }.joined(separator: " "))"
                    )
                    .accessibilityIdentifier("asked")
                    Text("Opened \(opened)").accessibilityIdentifier("opened")
                }
                .foregroundStyle(.secondary)
                PurserChart($request, reads: reads, values: values, compact: isCompact) { target in
                    opened =
                        switch target {
                        case .day(let day): day.iso
                        case .category(let category): category
                        }
                }
                // Another chart, not another answer.
                .id(sample)
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .onChange(of: sample, initial: true) { request = sample.request }
    }
}
