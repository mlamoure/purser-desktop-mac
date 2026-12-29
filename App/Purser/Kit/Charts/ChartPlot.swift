import PurserKit
import SwiftUI

/// Draws a chart, reads its days or bars to the pointer, the keyboard and VoiceOver, and opens them.
///
/// ← and → read the day before and after, with Shift a week; with Option the scheduled day before
/// and after; Home and End the ends. Return opens the day that is read, and Escape closes its card.
struct ChartPlot: View {
    let model: any ChartModel
    var height = ChartPlot.fullHeight
    let onOpen: (ChartTarget) -> Void

    static let fullHeight = 210.0
    static let compactHeight = 170.0

    @State private var reading: ChartReading
    @FocusState private var isFocused: Bool

    init(
        model: any ChartModel, height: Double = ChartPlot.fullHeight,
        onOpen: @escaping (ChartTarget) -> Void
    ) {
        self.model = model
        self.height = height
        self.onOpen = onOpen
        _reading = State(initialValue: ChartReading(model))
    }

    var body: some View {
        if let reason = model.emptyReason {
            Text(reason)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: height * 0.6)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                chart
                ForEach(model.notes, id: \.self) { note in
                    Label(note.text, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(note.tone.wordColor)
                        .help(note.hint ?? "")
                        .accessibilityHint(note.hint ?? "")
                }
                if !model.legend.isEmpty { ChartLegend(keys: model.legend) }
            }
        }
    }

    private var chart: some View {
        drawing
            .accessibilityElement(children: .ignore)
            // On the Mac an element without a role of its own has no value.
            .accessibilityAddTraits(.isImage)
            .accessibilityLabel(model.summary)
            .accessibilityValue(reading.stepOrFirst?.card.spoken ?? "")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: reading.move(.by(1))
                case .decrement: reading.move(.by(-1))
                @unknown default: break
                }
            }
            .accessibilityAction(named: "Open") { open() }
            .accessibilityActions {
                if !reading.scheduled.isEmpty {
                    Button("Next Scheduled Day") { reading.move(.nextScheduled) }
                    Button("Previous Scheduled Day") { reading.move(.previousScheduled) }
                }
            }
            .accessibilityChartDescriptor(ChartDescriptor(model: model))
            .accessibilityIdentifier("chart")
            // Outside the element, which then says that it has the keyboard.
            .contentShape(.focusEffect, .rect(cornerRadius: 6).inset(by: -4))
            .focusable()
            .focused($isFocused)
            .onKeyPress(phases: [.down, .repeat], action: press)
            .onChange(of: isFocused) { _, isFocused in
                if !isFocused, !reading.isPinned { reading.point(atStep: nil) }
            }
            .onChange(of: model.steps) { reading.show(model) }
            // Its card may hang over what is below.
            .zIndex(1)
    }

    @ViewBuilder private var drawing: some View {
        switch model.layout {
        case .plot:
            ChartCanvas(
                model: model, reading: $reading, onClick: click
            )
            .frame(height: height)
        case .rows(let groups):
            ChartRows(groups: groups, reading: $reading, onClick: click)
        }
    }

    private func click() {
        isFocused = true
        open()
    }

    private func open() {
        if let target = reading.open() { onOpen(target) }
    }

    private func press(_ press: KeyPress) -> KeyPress.Result {
        let isRow = if case .rows = model.layout { true } else { false }
        let modifiers = press.modifiers.intersection([.shift, .option, .command, .control])
        let count = modifiers == .shift && model.isByDay ? 7 : 1
        switch (press.key, modifiers) {
        case (.leftArrow, []), (.leftArrow, .shift): reading.move(.by(-count))
        case (.rightArrow, []), (.rightArrow, .shift): reading.move(.by(count))
        case (.upArrow, []) where isRow: reading.move(.by(-1))
        case (.downArrow, []) where isRow: reading.move(.by(1))
        case (.leftArrow, .option) where !reading.scheduled.isEmpty:
            reading.move(.previousScheduled)
        case (.rightArrow, .option) where !reading.scheduled.isEmpty: reading.move(.nextScheduled)
        case (.home, []): reading.move(.first)
        case (.end, []): reading.move(.last)
        case (.return, []): open()
        case (.escape, []): return reading.close() ? .handled : .ignored
        default: return .ignored
        }
        return .handled
    }
}
