import AppKit

/// Every command the app has. Its place in the menu bar, its title and its keys are in
/// `CommandTable.menus` below; what it does is with whoever performs it (`CommandHandling`).
///
/// To add a command: a case here, and a line in `CommandTable.menus`. The table in
/// tests/app/Shell/menus.txt lists it too, and a test compares the two.
enum CommandID: String, CaseIterable {
    // Purser
    case about, settings, checkForUpdates, connectToServer, signOut
    // File
    case newTransaction, newSchedule, newWindow, newTab, importFile, exportFile, share,
        pageSetup, printPage
    // File › Budget
    case newBudget, newBudgetLine, seasonalAmounts, renameBudget, copyBudget, activateBudget
    case archiveBudget, restoreBudget, deleteBudget, currentPeriod
    // Edit
    case duplicate, delete, find, findNext, useSelectionForFind, searchEveryAccount
    // View
    case nextView, previousView, toggleSidebar, toggleAgent, toggleBalanceChart, showVoided
    case showMemos, showFilter
    // View › Period
    case thisMonth, lastMonth, thisQuarter, thisYear, last12Months, customDates
    case showHiddenAccounts, showClosedAccounts, showEstimateDetails
    // Go
    case goBack, goForward, goTo, goOverview, goAttention, goTransactions, goSpending, goBills
    case goBudgets, goInvestments, goAccounts, nextAccount, previousAccount, previousPeriod
    case nextPeriod
    // Account
    case syncNow, syncAllAccounts, reconcile, renameAccount, accountType, minimumBalance
    case creditLimit, statementDay, kindAndTaxType, holdingsSettings, securedBy
    case startingBalance, feedSettings, newAccount, mergeSplitEntries
    case favoriteAccount, hideAccount, closeAccount
    // Account › Holdings
    case addPosition, setQuantity, recordBuy, recordSplit, closePosition, showClosedLots
    case voidClosedLot, setTarget, classifyHolding, importLots, whatIfISell
    // Account › Loan, Account › Property
    case recordBalance, changeBalance, loanTerms
    case recordValue, changeValue, editPropertyDetails, disposeProperty
    // Transaction
    case editTransaction, category, split, markCleared, confirmMatch, notThisOne, findTransfer
    case goToSchedule, openInRegister, sendToAI, showHistory, voidTransaction
    case removeSplit, confirmCategory, unlinkTransfer, unmerge, undoValueChange
    case acceptAdjustment, markPaid, postTransaction, restoreTransaction
    // Transaction › Schedule
    case showOccurrences, pauseSchedule, resumeSchedule, endSchedule, enterOccurrence
    case overrideOccurrence, recordStatement, updateEvidence, resetOccurrence, skipOccurrence
    case viewForecast, detectSchedules
    // Agent
    case askAboutSelection, haveAgentChange, askAboutPage, addToQuestion, newThread, requests
    case connectAgent
    // Help
    case help, keyboardShortcuts, whatsNew, copyLogs, reportProblem
}

/// A submenu whose items come from the page or the table that has the keyboard.
enum SubmenuID: String, CaseIterable {
    case budget, columns, sortBy, holdings, loan, property, schedule, decision, period
}

struct Command {
    let id: CommandID
    /// What the menu says. `CommandHandling.commandTitle` can say it otherwise: Show, Hide.
    let title: String
    let shortcut: Shortcut?
}

/// Keys as the menu shows them: `Shortcut("⇧⌘N")`.
struct Shortcut: Hashable, CustomStringConvertible {
    let description: String
    /// As `NSMenuItem.keyEquivalent` takes it.
    let key: String
    let modifiers: NSEvent.ModifierFlags

    static func == (a: Shortcut, b: Shortcut) -> Bool { a.description == b.description }
    func hash(into hasher: inout Hasher) { hasher.combine(description) }

    private static let symbols: [(Character, NSEvent.ModifierFlags)] = [
        ("⌃", .control), ("⌥", .option), ("⇧", .shift), ("⌘", .command),
    ]
    private static let keys: [Character: Int] = [
        "↑": NSUpArrowFunctionKey, "↓": NSDownArrowFunctionKey, "←": NSLeftArrowFunctionKey,
        "→": NSRightArrowFunctionKey, "↩": NSCarriageReturnCharacter, "⌫": NSBackspaceCharacter,
    ]

    /// The modifiers in Apple's order, then one key.
    init(_ keys: String) {
        description = keys
        modifiers = Self.symbols.reduce(into: []) { flags, symbol in
            if keys.contains(symbol.0) { flags.insert(symbol.1) }
        }
        let key = keys.last ?? " "
        self.key =
            Self.keys[key].flatMap(UnicodeScalar.init).map { String(Character($0)) }
            ?? key.lowercased()
    }
}

indirect enum MenuEntry {
    case command(Command)
    /// The system's own command, sent to the first responder.
    case system(String, Selector, Shortcut?, tag: Int = 0)
    case separator
    case submenu(SubmenuID, String, [MenuEntry])
    /// The views of the page in front: the choices of its switcher in the toolbar.
    case pageViews
    case services

    static func item(_ id: CommandID, _ title: String, _ keys: String? = nil) -> MenuEntry {
        .command(Command(id: id, title: title, shortcut: keys.map(Shortcut.init)))
    }

    static func system(_ title: String, _ action: String, _ keys: String? = nil) -> MenuEntry {
        .system(title, Selector(action), keys.map(Shortcut.init))
    }
}

/// The whole menu bar (DESIGN.md §9).
enum CommandTable {
    typealias Menu = (title: String, entries: [MenuEntry])

    // Register a page's commands here, in their menu.
    static let menus: [Menu] = [
        (
            "Purser",
            [
                .item(.about, "About Purser"),
                .separator,
                .item(.settings, "Settings…", "⌘,"),
                .item(.checkForUpdates, "Check for Updates…"),
                .separator,
                .item(.connectToServer, "Connect to a Server…"),
                .item(.signOut, "Sign Out"),
                .separator,
                .services,
                .separator,
                .system("Hide Purser", "hide:", "⌘H"),
                .system("Hide Others", "hideOtherApplications:", "⌥⌘H"),
                .system("Show All", "unhideAllApplications:"),
                .separator,
                .system("Quit Purser", "terminate:", "⌘Q"),
            ]
        ),
        (
            "File",
            [
                .item(.newTransaction, "New Transaction", "⌘N"),
                .item(.newSchedule, "New Scheduled Transaction…", "⇧⌘N"),
                .item(.newWindow, "New Window", "⌥⌘N"),
                .item(.newTab, "New Tab", "⌘T"),
                .separator,
                .submenu(
                    .budget, "Budget",
                    [
                        .item(.newBudget, "New Budget…"),
                        .item(.newBudgetLine, "New Budget Line…"),
                        .item(.seasonalAmounts, "Seasonal Amounts…"),
                        .separator,
                        .item(.renameBudget, "Rename…"),
                        .item(.copyBudget, "Copy…"),
                        .item(.activateBudget, "Make Active"),
                        .item(.archiveBudget, "Archive…"),
                        .item(.restoreBudget, "Restore"),
                        .item(.deleteBudget, "Delete…"),
                        .separator,
                        .item(.previousPeriod, "Previous Period", "⌥⌘←"),
                        .item(.nextPeriod, "Next Period", "⌥⌘→"),
                        .item(.currentPeriod, "This Month"),
                    ]),
                .separator,
                .item(.importFile, "Import…", "⇧⌘I"),
                .item(.exportFile, "Export…", "⇧⌘E"),
                .item(.share, "Share…"),
                .separator,
                .system("Close Window", "performClose:", "⌘W"),
                .separator,
                .item(.pageSetup, "Page Setup…", "⇧⌘P"),
                .item(.printPage, "Print…", "⌘P"),
            ]
        ),
        (
            "Edit",
            [
                .system("Undo", "undo:", "⌘Z"),
                .system("Redo", "redo:", "⇧⌘Z"),
                .separator,
                .system("Cut", "cut:", "⌘X"),
                .system("Copy", "copy:", "⌘C"),
                .system("Paste", "paste:", "⌘V"),
                .item(.duplicate, "Duplicate", "⌘D"),
                .item(.delete, "Delete", "⌘⌫"),
                .system("Select All", "selectAll:", "⌘A"),
                .separator,
                .item(.find, "Find…", "⌘F"),
                .item(.findNext, "Find Next", "⌘G"),
                .item(.useSelectionForFind, "Use Selection for Find", "⌘E"),
                .item(.searchEveryAccount, "Search Every Account…", "⌥⌘F"),
            ]
        ),
        (
            "View",
            [
                .pageViews,
                .item(.nextView, "Next View", "⇧⌘]"),
                .item(.previousView, "Previous View", "⇧⌘["),
                .separator,
                .item(.toggleSidebar, "Hide Sidebar", "⌃⌘S"),
                .item(.toggleAgent, "Show Agent", "⌥⌘A"),
                .item(.toggleBalanceChart, "Hide Balance Chart", "⌥⌘B"),
                .separator,
                .submenu(.columns, "Columns", []),
                .submenu(.sortBy, "Sort By", []),
                .item(.showFilter, "Filter…"),
                .submenu(
                    .period, "Period",
                    [
                        .item(.thisMonth, "This Month"),
                        .item(.lastMonth, "Last Month"),
                        .item(.thisQuarter, "This Quarter"),
                        .item(.thisYear, "This Year"),
                        .item(.last12Months, "Last 12 Months"),
                        .separator,
                        .item(.customDates, "Custom Dates"),
                    ]),
                .item(.showMemos, "Show Memos"),
                .item(.showVoided, "Show Voided"),
                .item(.showHiddenAccounts, "Show Hidden Accounts"),
                .item(.showClosedAccounts, "Show Closed Accounts"),
                .item(.showEstimateDetails, "Show Estimate Details"),
                .separator,
                .system("Customize Toolbar…", "runToolbarCustomizationPalette:"),
                .separator,
                .system("Enter Full Screen", "toggleFullScreen:", "⌃⌘F"),
            ]
        ),
        (
            "Go",
            [
                .item(.goBack, "Back", "⌘["),
                .item(.goForward, "Forward", "⌘]"),
                .separator,
                .item(.goTo, "Go To…", "⌘K"),
                .separator,
                .item(.goOverview, "Overview", "⌘1"),
                .item(.goAttention, "Needs Attention", "⌘2"),
                .item(.goTransactions, "Transactions", "⌘3"),
                .item(.goSpending, "Spending", "⌘4"),
                .item(.goBills, "Bills & Income", "⌘5"),
                .item(.goBudgets, "Budgets", "⌘6"),
                .item(.goInvestments, "Investments", "⌘7"),
                .item(.goAccounts, "Accounts", "⌘8"),
                .separator,
                .item(.nextAccount, "Next Account", "⌥⌘↓"),
                .item(.previousAccount, "Previous Account", "⌥⌘↑"),
                .separator,
                .item(.previousPeriod, "Previous Period", "⌥⌘←"),
                .item(.nextPeriod, "Next Period", "⌥⌘→"),
            ]
        ),
        (
            "Account",
            [
                .item(.syncNow, "Sync Now", "⌘R"),
                .item(.syncAllAccounts, "Sync All Accounts", "⇧⌘R"),
                .separator,
                .item(.reconcile, "Reconcile…"),
                .separator,
                .item(.renameAccount, "Rename…"),
                .item(.accountType, "Account Type…"),
                .item(.minimumBalance, "Minimum Balance…"),
                .item(.creditLimit, "Credit Limit…"),
                .item(.statementDay, "Statement Closing Day…"),
                .item(.kindAndTaxType, "Kind and Tax Type…"),
                .item(.holdingsSettings, "Holdings Settings…"),
                .item(.securedBy, "Secured By…"),
                .item(.startingBalance, "Starting Balance from Bank…"),
                .item(.feedSettings, "Bank Feed Settings…"),
                .separator,
                .item(.newAccount, "New Account…"),
                .item(.mergeSplitEntries, "Match Split Entries…"),
                .separator,
                .submenu(
                    .holdings, "Holdings",
                    [
                        .item(.addPosition, "Add Position…"),
                        .item(.setQuantity, "Set Quantity…"),
                        .item(.recordBuy, "Record Buy…"),
                        .item(.recordSplit, "Record Split…"),
                        .item(.closePosition, "Close Position…"),
                        .separator,
                        .item(.showClosedLots, "Show Closed Lots"),
                        .item(.voidClosedLot, "Void Closed Lot…"),
                        .separator,
                        .item(.setTarget, "Set Target…"),
                        .item(.classifyHolding, "Classify Holding…"),
                        .separator,
                        .item(.importLots, "Import Lots…"),
                        .item(.whatIfISell, "What If I Sell…"),
                    ]),
                .submenu(
                    .loan, "Loan",
                    [
                        .item(.recordBalance, "Record Balance…"),
                        .item(.changeBalance, "Change Balance…"),
                        .item(.loanTerms, "Loan Terms…"),
                    ]),
                .submenu(
                    .property, "Property",
                    [
                        .item(.recordValue, "Record Value…"),
                        .item(.changeValue, "Change Value…"),
                        .item(.editPropertyDetails, "Edit Details…"),
                        .item(.disposeProperty, "Sell or Dispose…"),
                    ]),
                .separator,
                .item(.favoriteAccount, "Add to Favorites"),
                .item(.hideAccount, "Hide Account"),
                .item(.closeAccount, "Close Account…"),
            ]
        ),
        (
            "Transaction",
            [
                .item(.editTransaction, "Edit", "↩"),
                .item(.category, "Category…", "⌘L"),
                .item(.sendToAI, "Send to AI for Categorization"),
                .item(.split, "Split…", "⌥⌘L"),
                .item(.removeSplit, "Remove Split…"),
                .item(.confirmCategory, "Confirm Category"),
                .item(.markCleared, "Mark as Cleared", "⌃⌘C"),
                .separator,
                .item(.confirmMatch, "Confirm Match", "⌘↩"),
                .item(.notThisOne, "Not This One"),
                .item(.findTransfer, "Find Transfer…"),
                .item(.unlinkTransfer, "Unlink Transfer…"),
                .item(.unmerge, "Undo Match…"),
                .item(.undoValueChange, "Undo Entry…"),
                .item(.acceptAdjustment, "Accept Adjustment…"),
                .submenu(.decision, "Decide", []),
                .separator,
                .submenu(
                    .schedule, "Schedule",
                    [
                        .item(.showOccurrences, "Show Occurrences"),
                        .item(.pauseSchedule, "Pause"),
                        .item(.resumeSchedule, "Resume"),
                        .item(.endSchedule, "End…"),
                        .separator,
                        .item(.enterOccurrence, "Enter"),
                        .item(.overrideOccurrence, "Override…"),
                        .item(.recordStatement, "Statement…"),
                        .item(.updateEvidence, "Update Evidence…"),
                        .item(.resetOccurrence, "Reset"),
                        .item(.skipOccurrence, "Skip…"),
                        .separator,
                        .item(.viewForecast, "View Forecast"),
                        .item(.detectSchedules, "Detect Now"),
                    ]),
                .item(.goToSchedule, "Go to Schedule"),
                .item(.openInRegister, "Open in Register"),
                .item(.markPaid, "Mark Paid…"),
                .item(.postTransaction, "Post"),
                .separator,
                .item(.showHistory, "Show History", "⌘I"),
                .item(.voidTransaction, "Void…"),
                .item(.restoreTransaction, "Restore"),
            ]
        ),
        (
            "Agent",
            [
                .item(.askAboutSelection, "Ask About Selection…", "⇧⌘A"),
                .item(.haveAgentChange, "Have Agent Change…", "⌥⇧⌘A"),
                .item(.askAboutPage, "Ask About This Page"),
                .item(.addToQuestion, "Add to Question"),
                .separator,
                .item(.toggleAgent, "Show Agent", "⌥⌘A"),
                .item(.newThread, "New Thread"),
                .item(.requests, "Requests"),
                .separator,
                .item(.connectAgent, "Connect an Agent…"),
            ]
        ),
        (
            "Window",
            [
                .system("Minimize", "performMiniaturize:", "⌘M"),
                .system("Zoom", "performZoom:"),
                .separator,
                .system("Show Previous Tab", "selectPreviousTab:"),
                .system("Show Next Tab", "selectNextTab:"),
                .system("Move Tab to New Window", "moveTabToNewWindow:"),
                .system("Merge All Windows", "mergeAllWindows:"),
                .separator,
                .system("Bring All to Front", "arrangeInFront:"),
            ]
        ),
        (
            "Help",
            [
                .item(.help, "Purser Help"),
                .item(.keyboardShortcuts, "Keyboard Shortcuts"),
                .item(.whatsNew, "What's New"),
                .separator,
                .item(.copyLogs, "Copy Logs"),
                .item(.reportProblem, "Report a Problem…"),
            ]
        ),
    ]

    /// The menus of `SubmenuID` that fill themselves when they open. Register one here; the others
    /// get their items in `menus` above.
    @MainActor static let liveSubmenus: [SubmenuID: () -> NSMenu] = [
        .columns: { TableMenu.columns.menu },
        .sortBy: { TableMenu.sortBy.menu },
        .decision: { AttentionMenu.shared.menu },
    ]

    static let commands: [CommandID: Command] = {
        var found: [CommandID: Command] = [:]
        func add(_ entries: [MenuEntry]) {
            for entry in entries {
                switch entry {
                // One that is in two menus is the same in both.
                case .command(let command): found[command.id] = command
                case .submenu(_, _, let entries): add(entries)
                default: break
                }
            }
        }
        for menu in menus { add(menu.entries) }
        return found
    }()
}
