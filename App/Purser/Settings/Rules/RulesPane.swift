import AppKit
import PurserKit
import SwiftUI

/// The Rules pane: what files, renames and links transactions on its own.
@Observable final class RulesPane: PaneHandling {
    let model: RulesModel
    let work = PaneWork()
    var kind = Rule.Kind.categorize { didSet { if kind != oldValue { fill() } } }
    var selection: Rule? { list.selected.row }

    @ObservationIgnored let session: AppSession
    @ObservationIgnored let list: PaneTable<Rule>
    var table: TableController<Rule> { list.table }

    static func make(_ session: AppSession) -> NSViewController {
        SettingsPaneController(session, height: 560) {
            RulesModel(session: session).map { RulesPane($0, session) }
        } content: {
            RulesView(pane: $0)
        }
    }

    init(_ model: RulesModel, _ session: AppSession) {
        self.model = model
        self.session = session
        list = PaneTable(
            name: "settings.rules", label: "Rules", defaults: session.preferences,
            columns: Self.columns(model), words: ("rule", "rules"), empty: "No rules yet.",
            linesPerRow: 2)
        table.typeSelect = { $0.sentence }
        table.spoken = { [values = model.values] in
            "\($0.sentence), \($0.state.words), \($0.appliedWords(values))"
        }
        table.onOpen = { [weak self] in
            if $0.actions.contains(.edit) { self?.perform(.edit, on: $0) }
        }
        table.rowMenu = { [weak self] in self?.menu(for: $0) }
        work.follow {
            _ = (model.rules, model.hasRead)
        } fill: { [weak self] in
            self?.fill()
        }
    }

    func resume() { model.resume() }
    func pause() { model.pause() }

    // MARK: The table

    private static func columns(_ model: RulesModel) -> [TableColumn<Rule>] {
        var priority = TableColumn<Rule>("priority", "Priority", kind: .amount) {
            CellContent($0.priority.formatted())
        }
        priority.width = 60
        var sentence = TableColumn<Rule>("rule", "Rule") { rule in
            var more = [rule.appliedWords(model.values)]
            if rule.isTargetClosed { more.append("its account is closed, so it files nothing") }
            if let note = rule.note { more.append(note) }
            return CellContent(
                rule.sentence, secondary: more.joined(separator: " · "),
                color: rule.state == .deleted ? .secondaryLabelColor : nil, help: rule.sentence)
        }
        sentence.width = 500
        var state = TableColumn<Rule>("state", "State") { rule in
            CellContent(
                rule.state.words,
                color: rule.state == .active ? nil : .secondaryLabelColor)
        }
        state.width = 80
        return [priority, sentence, state]
    }

    func fill() {
        let rules = model.rules(kind)
        // Transfer rules have no order: each is about its own two accounts.
        table.table.tableColumn(withIdentifier: .init("priority"))?.isHidden = kind == .transfers
        if model.hasRead || !rules.isEmpty { list.show(rules) }
    }

    private func menu(for rules: [Rule]) -> NSMenu? {
        guard model.canWrite, let rule = rules.first, !rule.actions.isEmpty else { return nil }
        let menu = NSMenu()
        for action in rule.actions {
            if action == .delete { menu.addItem(.separator()) }
            menu.addItem(
                PaneMenuItem(action.rawValue, isOn: !work.isBusy) { [weak self] in
                    self?.perform(action, on: rule)
                })
        }
        return menu
    }

    // MARK: Commands

    func can(_ action: Rule.Action, _ rule: Rule?) -> Bool {
        model.canWrite && !work.isBusy && rule?.actions.contains(action) == true
            && (action != .edit || session.today != nil)
    }

    func canPerform(_ command: CommandID) -> Bool {
        command == .delete && can(.delete, selection)
    }

    func perform(_ command: CommandID) {
        if command == .delete, let selection { perform(.delete, on: selection) }
    }

    func perform(_ action: Rule.Action, on rule: Rule) {
        guard can(action, rule) else { return }
        switch action {
        case .activate, .resume: activate(rule)
        case .pause: set(rule, .paused, failure: "The rule could not be paused.")
        case .edit: edit(rule)
        case .links: showLinks(rule)
        case .delete:
            work.ask("Delete this rule?", detail: rule.deletion, action: "Delete Rule") {
                [weak self] in
                self?.set(rule, .deleted, failure: "The rule could not be deleted.")
            }
        }
    }

    private func set(_ rule: Rule, _ state: Rule.State, failure: String) {
        work.run(failure) { [model] in
            _ = try await model.set(rule, state)
            return nil
        }
    }

    /// Activates a rule. Where that would link pairs at once, the server's count is asked about
    /// first, and again if it changed meanwhile.
    private func activate(_ rule: Rule, confirming count: Int? = nil) {
        work.run("The rule could not be activated.") { [weak self, model] in
            let asked = try await model.set(rule, .active, confirming: count)
            if let asked { self?.ask(asked) { self?.activate(rule, confirming: asked.count) } }
            return nil
        }
    }

    private func ask(_ asked: LinkConfirmation, then act: @escaping () -> Void) {
        work.ask(asked.question ?? "", detail: nil, action: asked.button, then: act)
    }

    private func edit(_ rule: Rule) {
        guard let window = work.window, let today = session.today else { return }
        TransferRuleSheet(
            form: TransferRuleForm(rule), accounts: model.accounts,
            today: today
        ) { [model, work] form in
            var count: Int?
            // The rule is saved once the person has agreed to the number it would link now.
            while true {
                var asked: LinkConfirmation?
                try await work.commit { asked = try await model.save(form, confirming: count) }
                guard let asked else { return }
                guard let window = work.window,
                    await Alerts.confirm(
                        asked.question ?? "", detail: nil, action: asked.button, undoable: false,
                        in: window)
                else { throw CancellationError() }
                count = asked.count
            }
        }
        .environment(\.values, session.values)
        .present(in: window)
    }

    private func showLinks(_ rule: Rule) {
        guard let window = work.window else { return }
        RuleLinksSheet(rule: rule, model: model, work: work)
            .environment(\.values, session.values)
            .present(in: window)
    }
}

extension Rule.State {
    var words: String {
        switch self {
        case .active: "active"
        case .draft: "draft"
        case .paused: "paused"
        case .deleted: "deleted"
        }
    }
}

struct RulesView: View {
    @Bindable var pane: RulesPane

    private var model: RulesModel { pane.model }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Show", selection: $pane.kind) {
                ForEach(Rule.Kind.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .frame(maxWidth: .infinity)
            SettingHelp(pane.kind.help)
            if let failure = model.failure, !model.hasRead { FailureView(words: failure) }
            PaneTableView(table: pane.list, rows: nil, problem: nil, height: nil)
            if model.canWrite { buttons }
            details.frame(maxWidth: .infinity, minHeight: 66, alignment: .topLeading)
        }
        .padding(20)
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            let change = pane.selection?.actions.first ?? .activate
            // One button for what the rule's state allows; a rule is never made here.
            button([.pause, .resume].contains(change) ? change : .activate)
            if pane.kind == .transfers {
                button(.edit)
                button(.links)
            }
            button(.delete)
            if pane.work.isBusy {
                ProgressView().controlSize(.small).accessibilityLabel("Working")
            }
        }
    }

    private func button(_ action: Rule.Action) -> some View {
        Button(action.rawValue) {
            if let rule = pane.selection { pane.perform(action, on: rule) }
        }
        .disabled(!pane.can(action, pane.selection))
    }

    @ViewBuilder private var details: some View {
        if let rule = pane.selection {
            VStack(alignment: .leading, spacing: 4) {
                Text(rule.sentence)
                Text(verbatim: "As stored: \(rule.stored)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
        } else if case let count = model.rules(pane.kind).count(where: { $0.state == .deleted }),
            count > 0
        {
            SettingHelp(
                "Deleted (\(count)): kept so the audit log and the links they made stay readable")
        }
    }
}
