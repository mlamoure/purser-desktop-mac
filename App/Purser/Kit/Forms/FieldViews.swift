import PurserKit
import SwiftUI

// The three fields in SwiftUI. Inside a `FormRow` each tells the form what is wrong with it.

struct DateFieldView: NSViewRepresentable {
    @Binding var value: LedgerDay
    let today: LedgerDay
    var earliest: LedgerDay?
    var latest: LedgerDay?

    func makeCoordinator() -> FieldReport { FieldReport() }

    func makeNSView(context: Context) -> DateField {
        DateField(value: value, today: today, values: context.environment.values)
    }

    func updateNSView(_ field: DateField, context: Context) {
        let report = context.coordinator
        report.take(context.environment, for: field)
        field.isEnabled = context.environment.isEnabled
        field.today = today
        field.earliest = earliest
        field.latest = latest
        field.value = value
        report.settle(field.problem)
        field.onChange = { [weak field] day in
            value = day
            report.changed(field?.problem, isFinished: true)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: DateField, context: Context) -> CGSize?
    {
        nsView.fittingSize
    }

    static func dismantleNSView(_ field: DateField, coordinator: FieldReport) {
        coordinator.leaveForm()
    }
}

struct AmountFieldView: NSViewRepresentable {
    @Binding var value: Money?
    let currency: String
    /// What stands in the empty field: an amount that counts until another is typed.
    var prompt: String?
    /// The decimal places the server takes: ten for a price.
    var places = 4

    func makeCoordinator() -> FieldReport { FieldReport() }

    func makeNSView(context: Context) -> AmountField {
        AmountField(
            value: value, currency: currency, places: places, values: context.environment.values)
    }

    func updateNSView(_ field: AmountField, context: Context) {
        let report = context.coordinator
        report.take(context.environment, for: field)
        field.isEnabled = context.environment.isEnabled
        field.currency = currency
        field.placeholderString = prompt
        field.value = value
        report.settle(field.problem)
        field.onChange = { [weak field] amount in
            value = amount
            report.changed(field?.problem)
        }
        field.onEditingEnd = { report.finished() }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AmountField, context: Context)
        -> CGSize?
    {
        CGSize(width: min(proposal.width ?? 130, 130), height: nsView.intrinsicContentSize.height)
    }

    static func dismantleNSView(_ field: AmountField, coordinator: FieldReport) {
        coordinator.leaveForm()
    }
}

struct CategoryFieldView: View {
    @Binding var value: String?
    let list: CategoryList
    /// What stands in the empty field.
    var prompt: String? = nil

    var body: some View {
        ComboField(value: $value, list: list, prompt: prompt)
            // A combo box reports a baseline above its text's, which lifts the label beside it.
            .alignmentGuide(.firstTextBaseline) { field in
                (field.height + NSFont.systemFont(ofSize: NSFont.systemFontSize).capHeight) / 2
            }
    }
}

private struct ComboField: NSViewRepresentable {
    @Binding var value: String?
    let list: CategoryList
    let prompt: String?

    func makeCoordinator() -> FieldReport { FieldReport() }

    func makeNSView(context: Context) -> CategoryField {
        let field = CategoryField(value: value, list: list)
        field.placeholderString = prompt
        return field
    }

    func updateNSView(_ field: CategoryField, context: Context) {
        let report = context.coordinator
        report.take(context.environment, for: field)
        field.isEnabled = context.environment.isEnabled
        if field.list.choices != list.choices { field.list = list }
        field.value = value
        report.settle(field.problem)
        field.onChange = { [weak field] choice in
            value = choice
            report.changed(field?.problem)
        }
        field.onEditingEnd = { report.finished() }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: CategoryField, context: Context)
        -> CGSize?
    {
        CGSize(width: min(proposal.width ?? 260, 260), height: nsView.intrinsicContentSize.height)
    }

    static func dismantleNSView(_ field: CategoryField, coordinator: FieldReport) {
        coordinator.leaveForm()
    }
}

/// Carries a field's problems to the form it is in.
@MainActor
final class FieldReport {
    private var state: FormState?
    private var name: FormFieldName?
    private var problem: String?

    func take(_ environment: EnvironmentValues, for field: NSView) {
        state = environment.formState
        name = environment.formField
        if let name { field.setAccessibilityLabel(name.label) }
    }

    func changed(_ problem: String?, isFinished: Bool = false) {
        self.problem = problem
        guard let name else { return }
        state?.changed(name.id, problem: problem)
        if isFinished { finished() }
    }

    func finished() {
        if let name { state?.leave(name.id) }
    }

    /// The page changed the value or its bounds. A view must not change the form while it updates.
    fileprivate func settle(_ problem: String?) {
        guard problem != self.problem else { return }
        self.problem = problem
        guard let state, let name else { return }
        Task { state.changed(name.id, problem: problem) }
    }

    func leaveForm() {
        guard let state, let name else { return }
        Task { state.remove(name.id) }
    }
}
