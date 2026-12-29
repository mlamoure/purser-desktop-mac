import AppKit
import PurserKit
import SwiftUI

/// Investments: every brokerage account together. The page is the frame around its views, which
/// `InvestmentSlots` lists; each is made when it is first shown.
final class InvestmentsPage: NSViewController, Page {
    let context: PageContext
    let choices: InvestmentChoices
    private let slots = InvestmentSlots.views()
    var made: [String: any InvestmentView] = [:]
    var shown: String
    private var searched = ""
    /// What the views remember that have not been shown since the window was restored.
    var remembered: [String: Data] = [:]
    private var following: Task<Void, Never>?
    private lazy var scopeView = makeScopeView()
    /// The choices in the toolbar, side by side.
    private let filters = NSStackView()

    init(route: Route, context: PageContext) {
        self.context = context
        choices = InvestmentChoices(preferences: context.session.preferences)
        shown = slots[0].view.id
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    isolated deinit { following?.cancel() }

    /// The view in front.
    var current: any InvestmentView { view(shown) }

    private func view(_ id: String) -> any InvestmentView {
        if let view = made[id] { return view }
        let slot = slots.first { $0.view.id == id } ?? slots[0]
        let view = slot.make(InvestmentPlace(context: context, choices: choices))
        made[slot.view.id] = view
        if let state = remembered.removeValue(forKey: id) { view.restoreState(state) }
        if !searched.isEmpty { view.search(searched) }
        return view
    }

    // MARK: Views

    override func loadView() { view = NSView() }

    override func viewDidLoad() {
        super.viewDidLoad()
        showCurrent()
        following = Task { [weak self, choices] in
            for await _ in Observations({ [weak self] in
                (self?.current.groups.count ?? 0, self?.current.subtitle, choices.group)
            }) {
                guard let self else { return }
                context.navigator.pageChanged()
            }
        }
    }

    private func showCurrent() {
        guard isViewLoaded else { return }
        let new = current
        for old in children where old !== new {
            old.view.removeFromSuperview()
            old.removeFromParent()
        }
        guard new.parent == nil else { return }
        addChild(new)
        new.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(new.view)
        NSLayoutConstraint.activate([
            new.view.topAnchor.constraint(equalTo: view.topAnchor),
            new.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            new.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            new.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private var scopePicker: InvestmentScopePicker {
        InvestmentScopePicker(
            choices: choices, groups: { [weak self] in self?.current.groups ?? [] },
            values: context.session.values)
    }

    private func makeScopeView() -> NSView {
        let content = NSHostingView(rootView: scopePicker)
        content.sizingOptions = [.intrinsicContentSize]
        return content
    }

    // MARK: The window

    var pageTitle: String { Route.investments.title }
    var pageSubtitle: String? { current.subtitle }
    /// One view is no choice.
    var views: [PageView] { slots.count > 1 ? slots.map(\.view) : [] }

    var currentView: String? {
        get { shown }
        set {
            guard let newValue, slots.contains(where: { $0.view.id == newValue }) else { return }
            shown = newValue
            showCurrent()
        }
    }

    var toolbarCommands: [CommandID] { current.toolbarCommands }
    /// A choice between one group and all of them is none.
    var toolbarFilter: NSView? {
        let shown = [current.groups.count > 1 ? scopeView : nil, current.toolbarFilter]
            .compactMap(\.self)
        if filters.arrangedSubviews != shown {
            for old in filters.arrangedSubviews { old.removeFromSuperview() }
            for new in shown { filters.addArrangedSubview(new) }
        }
        return shown.isEmpty ? nil : filters
    }
    var filterPanel: NSViewController? {
        let scope = current.groups.count > 1 ? scopePicker : nil
        let own = current.filterChoice
        guard scope != nil || own != nil else { return nil }
        return VStack(alignment: .leading, spacing: 10) {
            scope
            own
        }
        .filterPanel(context.session.values, isButton: false)
    }

    var filterMenu: [NSMenuItem] {
        let own = current.filterMenu
        guard current.groups.count > 1 else { return own }
        return scopePicker.menuItems + (own.isEmpty ? [] : [.separator()]) + own
    }

    var agentAnchors: [AgentAnchor] { current.agentAnchors }
    var agentAnchor: AgentAnchor? { agentAnchors.count == 1 ? agentAnchors[0] : nil }
    var agentFilters: JSONValue? { current.agentFilters }

    func search(_ text: String) {
        searched = text
        for view in made.values { view.search(text) }
    }

    // MARK: Commands

    func canPerform(_ command: CommandID) -> Bool { current.canPerform(command) }
    func commandTitle(_ command: CommandID) -> String? { current.commandTitle(command) }
    func commandStatus(_ command: CommandID) -> CommandStatus? { current.commandStatus(command) }
    func perform(_ command: CommandID) { current.perform(command) }
}

extension InvestmentsPage: CommandChecking {
    func isOn(_ command: CommandID) -> Bool { current.isOn(command) }
}

/// In the toolbar: every account, or those of one group.
struct InvestmentScopePicker: View {
    @Bindable var choices: InvestmentChoices
    let groups: () -> [String]
    let values: Values

    var body: some View {
        Picker("Accounts", selection: scope) {
            Text("All Accounts").tag(String?.none)
            Divider()
            ForEach(groups(), id: \.self) { group in
                Text("\(values.choice(.investmentGroup, group)) Accounts").tag(String?.some(group))
            }
        }
        .labelsHidden()
        .fixedSize()
        .help("Accounts")
        .accessibilityIdentifier("investments.scope")
    }

    /// The same choices in a menu.
    var menuItems: [NSMenuItem] {
        let shown = scope.wrappedValue
        let all = ActionItem("All Accounts", isOn: shown == nil) { choices.group = nil }
        return [all, .separator()]
            + groups().map { group in
                ActionItem(
                    "\(values.choice(.investmentGroup, group)) Accounts", isOn: group == shown
                ) { choices.group = group }
            }
    }

    /// A remembered group that no account is in any more shows as what is read: all of them.
    private var scope: Binding<String?> {
        Binding {
            choices.group.flatMap { groups().contains($0) ? $0 : nil }
        } set: {
            choices.group = $0
        }
    }
}
