import AppKit
import PurserKit
import SwiftUI

/// What a view of investments is about: the Investments page, or one account's own page.
@MainActor struct InvestmentPlace {
    let context: PageContext
    /// The account whose page the view is on. Nil on Investments.
    var account: String?
    /// The group, the period and the day, which all the views of a page share.
    let choices: InvestmentChoices
}

/// A view of investments: it fills Investments under its segment, and a brokerage account's page
/// beside the register.
@MainActor protocol InvestmentView: NSViewController, CommandChecking {
    /// The line under the window's title, on Investments.
    var subtitle: String? { get }
    /// The groups of accounts there are to choose between, by the server's names.
    var groups: [String] { get }
    var toolbarCommands: [CommandID] { get }
    /// A choice of the view's own, beside the group of accounts.
    var toolbarFilter: NSView? { get }
    /// The same choice, for the panel of View › Filter….
    var filterChoice: AnyView? { get }
    /// The same choice, for the menu of a toolbar that has no room for it.
    var filterMenu: [NSMenuItem] { get }
    var agentAnchors: [AgentAnchor] { get }
    var agentFilters: JSONValue? { get }
    func search(_ text: String)
    /// IDs and layout only: it is written to disk.
    func saveState() -> Data?
    func restoreState(_ data: Data)
}

extension InvestmentView {
    var subtitle: String? { nil }
    var groups: [String] { [] }
    var toolbarCommands: [CommandID] { [] }
    var toolbarFilter: NSView? { nil }
    var filterChoice: AnyView? { nil }
    var filterMenu: [NSMenuItem] { [] }
    var agentAnchors: [AgentAnchor] { [] }
    var agentFilters: JSONValue? { nil }
    func search(_ text: String) {}
    func saveState() -> Data? { nil }
    func restoreState(_ data: Data) {}
    func canPerform(_ command: CommandID) -> Bool { false }
    func isOn(_ command: CommandID) -> Bool { false }
    func perform(_ command: CommandID) {}
}

/// The views of investments, and what other parts of the app add to them. Each is filled in here,
/// in one line; the page shows what there is.
@MainActor enum InvestmentSlots {
    typealias Maker = (InvestmentPlace) -> any InvestmentView

    static let holdings: Maker = { HoldingsController($0) }
    static let performance: Maker? = { PerformanceController($0) }
    static let allocation: Maker? = { AllocationController($0) }
    /// Shown for every account together, and for an account that is taxed.
    static let tax: Maker? = { TaxController($0) }

    /// Opens the import of a broker's lot list, for an account or for one of its holdings.
    static let importLots: ((_ account: String, _ symbol: String?, AppSession, NSWindow) -> Void)? =
        { LotImportSheet.open(account: $0, symbol: $1, session: $2, in: $3) }
    /// Opens What If I Sell for a holding.
    static let whatIfISell: ((_ account: String, _ symbol: String, AppSession, NSWindow) -> Void)? =
        { SellSheet.open(scope: .all, account: $0, symbol: $1, session: $2, in: $3) }

    /// In the web's order.
    static func views(taxed: Bool = true) -> [(view: PageView, make: Maker)] {
        [
            ("holdings", "Holdings", holdings), ("performance", "Performance", performance),
            ("allocation", "Allocation", allocation), ("tax", "Tax", taxed ? tax : nil),
        ].compactMap { id, title, make in
            make.map { (PageView(id: id, title: title), $0) }
        }
    }
}
