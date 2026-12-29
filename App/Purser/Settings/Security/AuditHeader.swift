import PurserKit
import SwiftUI

/// Above the audit log's table: its view, its filter, and what is filtered.
struct AuditHeader: View {
    let model: AuditModel
    let remove: (AuditFilter.Token) -> Void
    let export: () -> Void

    @State private var isFiltering = false
    @Environment(\.values) private var values

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Audit views", selection: $model.filter.view) {
                    ForEach(AuditFilter.View.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .accessibilityIdentifier("audit.view")
                filterButton
                // Another period is one of the tokens below.
                if model.filter.request == nil, !model.filter.tokens.contains(.period) {
                    Text(verbatim: model.filter.period.words(values)).foregroundStyle(.secondary)
                }
                Spacer()
                if model.isReading || model.isExporting {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel(model.isExporting ? "Exporting" : "Loading")
                }
                Button("Export…", action: export)
                    .disabled(!model.isRead || model.problem != nil || model.isExporting)
                    .accessibilityIdentifier("audit.export")
            }
            tokens
            if model.filter.needsEvidence { note(AuditWords.evidenceNote) }
            // When the entries cannot be read either, the table says so once.
            if model.options == nil, model.problem == nil, let problem = model.optionsProblem {
                ProblemText(problem.sentence)
            }
            if let problem = model.options?.captureProblem(values) {
                Label {
                    note(problem)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(
                        .readableOrange
                    )
                    .accessibilityLabel("Warning")
                }
            }
            if let problem = model.problem, !model.entries.isEmpty {
                HStack {
                    ProblemText(problem.sentence)
                    Button("Try Again") { model.retry() }.controlSize(.small)
                }
            }
            note(AuditWords.intro)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var filterButton: some View {
        let count = model.filter.tokens.count
        return Button {
            isFiltering.toggle()
        } label: {
            Label("Filter", systemImage: "line.3.horizontal.decrease")
        }
        .accessibilityValue(count > 0 ? values.count(count, "filter on", "filters on") : "")
        .accessibilityIdentifier("audit.filter")
        .popover(isPresented: $isFiltering, arrowEdge: .bottom) {
            AuditFilterPanel(model: model).environment(\.values, values)
        }
    }

    @ViewBuilder private var tokens: some View {
        if !model.filter.tokens.isEmpty {
            WrappingRow(spacing: 6) {
                ForEach(model.filter.tokens, id: \.self) { token in
                    let words = model.filter.words(token, model.options, values)
                    Button {
                        remove(token)
                    } label: {
                        HStack(spacing: 4) {
                            Text(verbatim: words).lineLimit(1)
                            Image(systemName: "xmark").imageScale(.small)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .help(
                        Text(
                            verbatim: token == .request
                                ? "Related request: \(model.filter.request ?? "")"
                                : "Remove This Filter")
                    )
                    .accessibilityLabel(Text(verbatim: "Remove filter: \(words)"))
                }
            }
        }
    }

    private func note(_ text: String) -> some View {
        SettingHelp(text).environment(\.settingHelpWidth, .infinity)
    }
}

/// The filter's popover. A change applies at once.
struct AuditFilterPanel: View {
    let model: AuditModel

    @State private var start: Date
    @State private var end: Date
    @Environment(\.values) private var values

    init(model: AuditModel) {
        self.model = model
        var (start, end) = (Date.now.addingTimeInterval(-7 * 86_400), Date.now)
        if case .between(let from, let through) = model.filter.period {
            (start, end) = (from, through)
        }
        _start = State(initialValue: start)
        _end = State(initialValue: end)
    }

    private enum PeriodChoice: Hashable {
        case period(AuditFilter.Period)
        case custom
    }

    private var typed: AuditFilter.Period { .between(start, end) }

    private var isCustom: Bool {
        if case .between = model.filter.period { true } else { false }
    }

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 14) {
            Form {
                Picker("Period", selection: period) {
                    ForEach(AuditFilter.Period.presets, id: \.self) {
                        Text(verbatim: $0.words(values)).tag(PeriodChoice.period($0))
                    }
                    Text(AuditFilter.Period.all.words(values)).tag(PeriodChoice.period(.all))
                    Divider()
                    Text("Custom").tag(PeriodChoice.custom)
                }
                .accessibilityIdentifier("audit.period")
                if isCustom {
                    Group {
                        DatePicker("From", selection: $start)
                        DatePicker("Through", selection: $end)
                    }
                    .datePickerStyle(.stepperField)
                    .environment(\.timeZone, values.timeZone)
                    if let problem = typed.problem { ProblemText(problem) }
                }
                choice(
                    "Integrator", "All integrators", $model.filter.integration,
                    (model.options?.integrations ?? []).map {
                        // Two integrations can have one name.
                        ($0.id, "\($0.name) · \($0.id.prefix(8))")
                    })
                choice(
                    "Account", "All accounts", $model.filter.account,
                    (model.options?.accounts ?? []).map { ($0.id, $0.name) })
                choice(
                    "Data type", "All data types", $model.filter.dataType,
                    (model.options?.dataTypes ?? []).map { ($0, $0) })
                choice(
                    "Outcome", "All outcomes", $model.filter.outcome,
                    ChoiceKind.auditOutcome.words.map { ($0.code, $0.words) })
                choice(
                    "Privacy use", "All calls", $model.filter.privacy,
                    ChoiceKind.auditPrivacy.words.map { ($0.code, $0.words) })
                Toggle(
                    "Only calls that included external identifiers",
                    isOn: $model.filter.onlyExternal)
            }
            .formStyle(.columns)
            HStack {
                Spacer()
                Button("Reset Filters") { model.filter = model.filter.reset }
                    .disabled(model.filter == model.filter.reset)
                    .accessibilityIdentifier("audit.reset")
            }
        }
        .padding(16)
        .frame(width: 420)
        .onChange(of: typed) { if isCustom, typed.problem == nil { model.filter.period = typed } }
    }

    private var period: Binding<PeriodChoice> {
        Binding {
            isCustom ? .custom : .period(model.filter.period)
        } set: {
            switch $0 {
            case .period(let period): model.filter.period = period
            case .custom: model.filter.period = typed.problem == nil ? typed : .between(end, end)
            }
        }
    }

    private func choice(
        _ label: String, _ any: String, _ value: Binding<String?>,
        _ options: [(id: String, name: String)]
    ) -> some View {
        Picker(label, selection: value) {
            Text(any).tag(String?.none)
            Divider()
            ForEach(options, id: \.id) { Text(verbatim: $0.name).tag(String?.some($0.id)) }
        }
        .accessibilityIdentifier("audit.\(label.lowercased())")
    }
}
