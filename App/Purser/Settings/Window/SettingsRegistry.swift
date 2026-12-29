import AppKit
import PurserKit

/// A section of the Settings window.
struct SettingsPane: Identifiable {
    let id: String
    let title: String
    let symbol: String
    /// Members do not see it at all.
    var isForAdministrators = false
    /// Nil until the pane is built.
    var make: (@MainActor (AppSession) -> NSViewController)?
}

/// A pane that can be opened at one of its rows or parts.
@MainActor protocol RowLanding: AnyObject {
    /// Goes there now, or once the row is read.
    func land(on row: String)
}

@MainActor enum SettingsRegistry {
    // Register a pane here: give its line a `make`.
    static let panes: [SettingsPane] = [
        SettingsPane(
            id: "overview", title: "Overview", symbol: "list.bullet.rectangle",
            make: SettingsOverviewPane.make),
        SettingsPane(
            id: "general", title: "General", symbol: "gearshape", make: GeneralPane.make),
        SettingsPane(
            id: "connections", title: "Connections", symbol: "building.columns",
            make: ConnectionsPane.make),
        SettingsPane(
            id: "categories", title: "Categories", symbol: "tag", make: CategoriesPane.make),
        SettingsPane(
            id: "rules", title: "Rules", symbol: "arrow.triangle.branch", make: RulesPane.make),
        SettingsPane(
            id: "market-data", title: "Market Data", symbol: "chart.xyaxis.line",
            make: MarketPane.make),
        SettingsPane(
            id: "agents", title: "Agents & API", symbol: "key", make: AgentsAPIPane.make),
        SettingsPane(
            id: "devices", title: "Devices", symbol: "laptopcomputer.and.iphone",
            make: DevicesPane.make),
        SettingsPane(
            id: "users", title: "Users", symbol: "person.2", isForAdministrators: true,
            make: UsersPane.make),
        SettingsPane(
            id: "security", title: "Security", symbol: "lock.shield", isForAdministrators: true,
            make: SecurityPane.make),
    ]

    /// Opens the Settings window at a pane, for a page that leads there, and at one of its rows by
    /// the id the server knows it by, or one of its parts by `SettingsSection.row`. The app sets it.
    static var open: (_ pane: String, _ row: String?) -> Void = { _, _ in }

    static func panes(forAdministrator isAdministrator: Bool) -> [SettingsPane] {
        panes.filter { isAdministrator || !$0.isForAdministrators }
    }
}
