import PurserKit
import SwiftUI

/// Which budget, which period, and what can be done with the budget: the page's controls in the
/// toolbar, or in a narrow window above the figures. Every command here is in File › Budget too.
struct BudgetsToolbar: View {
    let model: BudgetsModel
    let values: Values
    var canPerform: (CommandID) -> Bool = { _ in false }
    var reason: (CommandID) -> String? = { _ in nil }
    var perform: (CommandID) -> Void = { _ in }

    var body: some View {
        if let budget = model.budget, let view = model.view {
            HStack(spacing: 8) {
                choice(budget)
                period(view)
                more(view)
            }
            .fixedSize()
        }
    }

    private func choice(_ budget: Budget) -> some View {
        Menu {
            Picker(
                "Budget",
                selection: Binding {
                    budget.id
                } set: {
                    model.choose($0)
                }
            ) {
                ForEach(model.listed) { Text(BudgetWords.choice($0)).tag($0.id) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Divider()
            Toggle(
                "Show Archived",
                isOn: Binding {
                    model.showsArchived
                } set: {
                    model.showArchived($0)
                })
        } label: {
            Text(Self.title(budget))
        }
        .help("Budget")
        .accessibilityLabel("Budget")
        .accessibilityValue(BudgetWords.choice(budget))
        .accessibilityIdentifier("budgets.choice")
    }

    /// Which one is active is said in the menu; the toolbar is short of room. A menu's title is
    /// never cut by itself, and a name can have 200 characters.
    static func title(_ budget: Budget) -> String {
        let name = budget.isArchived ? BudgetWords.choice(budget) : budget.name
        return name.count > 26 ? "\(name.prefix(25))…" : name
    }

    private func period(_ view: BudgetView) -> some View {
        HStack(spacing: 2) {
            Button("Previous Period", systemImage: "chevron.left") { perform(.previousPeriod) }
                .help("Previous Period")
                .accessibilityIdentifier("budgets.previous")
            Menu(view.label(values)) {
                Button(view.currentLabel) { perform(.currentPeriod) }.disabled(view.isCurrent)
            }
            .menuIndicator(.hidden)
            .monospacedDigit()
            .accessibilityLabel("Period")
            .accessibilityValue(view.label(values))
            .accessibilityIdentifier("budgets.period")
            Button("Next Period", systemImage: "chevron.right") { perform(.nextPeriod) }
                .help("Next Period")
                .accessibilityIdentifier("budgets.next")
        }
        .labelStyle(.iconOnly)
    }

    private func more(_ view: BudgetView) -> some View {
        Menu {
            item(.newBudget)
            Divider()
            ForEach(Self.changes, id: \.self) { item($0) }
        } label: {
            Label("Budget Commands", systemImage: "ellipsis").labelStyle(.iconOnly)
        }
        .menuIndicator(.hidden)
        .help("Budget Commands")
        .accessibilityIdentifier("budgets.more")
    }

    private static let changes: [CommandID] = [
        .renameBudget, .copyBudget, .activateBudget, .archiveBudget, .restoreBudget, .deleteBudget,
    ]

    /// All of it in a menu.
    var menuItems: [NSMenuItem] {
        let budgets = model.listed.map { budget in
            ActionItem(BudgetWords.choice(budget), isOn: budget.id == model.budget?.id) {
                model.choose(budget.id)
            }
        }
        let archived = ActionItem("Show Archived", isOn: model.showsArchived) {
            model.showArchived(!model.showsArchived)
        }
        let commands = NSMenuItem(title: "Budget Commands", action: nil, keyEquivalent: "")
        let more = NSMenu(title: commands.title)
        more.items =
            [CommandCenter.menuItem(.newBudget), .separator()]
            + Self.changes.map(CommandCenter.menuItem)
        commands.submenu = more
        return budgets + [.separator(), archived, .separator()]
            + [CommandID.previousPeriod, .currentPeriod, .nextPeriod].map(CommandCenter.menuItem)
            + [.separator(), commands]
    }

    private func item(_ command: CommandID) -> some View {
        Button(CommandTable.commands[command]?.title ?? "") { perform(command) }
            .disabled(!canPerform(command))
            .help(reason(command) ?? "")
    }
}
