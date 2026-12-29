import AppKit
import PurserKit
import SwiftUI

/// Where other parts of the app put what is theirs on an account's page. Each is filled in here, in
/// one line; the page works without any of them.
@MainActor enum AccountSlots {
    // MARK: Editing

    /// The fields of a row that can be edited, or nil: Return and a double click then edit it.
    static let editors: ((AccountPage, RegisterItem) -> RowEditors?)? = {
        $0.editing?.editors(for: $1)
    }
    /// What Return and a double click do on a line without fields.
    static let open: ((AccountPage, RegisterItem) -> Void)? = { $0.editing?.open($1) }
    /// Commands on the selected rows that the page itself does not have, such as Category….
    static let actions: ((AccountPage) -> any CommandHandling)? = { AccountEditing($0) }
    /// Their items in a row's menu, under the page's own, for the rows it is opened on.
    static let rowMenu: ((AccountPage, [RegisterItem]) -> [NSMenuItem])? = {
        $0.editing?.menu(for: $1) ?? []
    }
    /// A chip in the Category cell: a recommended split, transfer or match.
    static let chip: ((AccountPage, RegisterItem) -> NSView?)? = { $0.editing?.chip(for: $1) }
    /// What Space shows for a row with a chip, in place of the row's details.
    static let preview: ((AccountPage, RegisterItem) -> NSViewController?)? = {
        $0.editing?.preview(of: $1)
    }

    // MARK: Kinds of account

    /// A brokerage account's own views, before those of the register: Holdings, Performance.
    static let brokerage: ((AccountPage) -> [(view: PageView, content: any InvestmentView)])? = {
        BrokerageViews.make(for: $0)
    }
    /// A loan's or a property's figures, around the balance chart. They are nothing for any other
    /// account, and a loan with terms puts a chart of its own in the balance chart's place.
    static let panel: ((AccountPage) -> AccountPanel?)? = { LoanPropertyPanel($0)?.parts }
}

/// What an account's page shows above its chart and under it.
struct AccountPanel {
    let lines: AnyView
    let figures: AnyView
    let reporting: any AccountPanelReporting
}

/// What the panel adds to the paper and the files of its page.
@MainActor protocol AccountPanelReporting: AnyObject {
    /// The titles of its tables that show now.
    var reportTables: [String] { get }
    /// Puts its facts, its figures and those tables in the page's report.
    func fill(_ report: inout Report)
}
