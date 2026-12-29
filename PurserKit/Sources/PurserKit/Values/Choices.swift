import Foundation

/// What a code from the server is about. The same code can read differently in two places, as in
/// the web app: `fifo` is "First in" in the account's options and "First bought" in a sale's
/// estimate.
public enum ChoiceKind: String, CaseIterable, Sendable {
    // Accounts
    case accountType, assetKind, holdingsSource, investmentKind, investmentGroup, taxTreatment
    case feedCostBasis, bankComparison, lotMethod, assetValueChange, bankProvider
    // Transactions
    case transactionStatus, clearing, historyChannel, askOutcome, fileFormat
    // Scheduled transactions
    case scheduleStatus, amountBasis, estimateBasis, paymentAmount, laterEstimate, amountType
    case dateType, amountMatch, payeeMatch, onDifference, certainty, evidenceState, evidenceSource
    // Budgets
    case budgetPeriod, budgetState
    // Investments
    case assetClass, mixOrigin, securityKind, lotTerm, lotStatus, acquisition, lotSelection
    case saleMethod, vestStatus, breakdown, performanceStep, chartRange, chartRangeInWords
    case chartMode, unknownFigure
    // Loans
    case loanKind, paymentFrequency, interestMethod, rateType, loanCurve
    // Needs attention and rules
    case attentionSort, ruleType, ruleState, matchField, matchMode, direction, matchDirection
    // Settings
    case aiProvider, priceProvider, askBefore, autoMatch, syncSchedule, plaidEnvironment
    case networkReach, repairDeferred, webhookKind, auditCategory, auditOutcome, auditPrivacy,
        userRole
    // Import
    case dateOrder
    // The agent
    case agentState, requestStatus, requestMode
}

extension Values {
    /// A code in words. One this release does not know becomes plain words (`some_value` is "Some
    /// value"); none is "—".
    public func choice(_ kind: ChoiceKind, _ code: String?) -> String {
        guard let code, !code.isEmpty else { return Self.missing }
        return kind.words.first { $0.code == code }?.words ?? Self.plainWords(code)
    }

    /// `credit_card` is "Credit card".
    public static func plainWords(_ code: String) -> String {
        let words = code.split { "_- ".contains($0) }.joined(separator: " ")
        return words.isEmpty ? code : words.prefix(1).uppercased() + words.dropFirst()
    }

    /// Why a figure is "—", from the server's reason: "no cost basis".
    public func reason(_ code: String?) -> String {
        guard let code else { return "not known" }
        return ChoiceKind.unknownFigure.words.first { $0.code == code }?.words ?? "not known"
    }
}

/// How accounts are grouped everywhere: everyday money first, then what is owned and owed.
public struct AccountGroup: Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let types: [String]

    public static let all = [
        AccountGroup(id: "banking", name: "Banking", types: ["checking", "savings", "cash"]),
        AccountGroup(id: "credit_cards", name: "Credit cards", types: ["credit_card"]),
        AccountGroup(id: "investments", name: "Investments", types: ["brokerage"]),
        AccountGroup(id: "property", name: "Property", types: ["property"]),
        AccountGroup(id: "loans", name: "Loans", types: ["loan"]),
    ]
    /// For a type a later server adds.
    public static let other = AccountGroup(id: "other", name: "Other", types: [])

    public static func of(_ type: String) -> AccountGroup {
        all.first { $0.types.contains(type) } ?? other
    }
}

extension ChoiceKind {
    /// Every code with its words, in the order a menu lists them.
    public var words: [(code: String, words: String)] {
        switch self {
        case .accountType, .assetKind, .holdingsSource, .investmentKind, .investmentGroup,
            .taxTreatment, .feedCostBasis, .bankComparison, .lotMethod, .assetValueChange,
            .bankProvider:
            accountWords
        case .transactionStatus, .clearing, .historyChannel, .askOutcome, .fileFormat,
            .scheduleStatus, .amountBasis, .estimateBasis, .paymentAmount, .laterEstimate,
            .amountType, .dateType, .amountMatch, .payeeMatch, .onDifference, .certainty,
            .evidenceState, .evidenceSource, .budgetPeriod, .budgetState:
            transactionWords
        case .assetClass, .mixOrigin, .securityKind, .lotTerm, .lotStatus, .acquisition,
            .lotSelection, .saleMethod, .vestStatus, .breakdown, .performanceStep, .chartRange,
            .chartRangeInWords, .chartMode, .unknownFigure, .loanKind, .paymentFrequency,
            .interestMethod,
            .rateType, .loanCurve:
            investmentWords
        case .attentionSort, .ruleType, .ruleState, .matchField, .matchMode, .direction,
            .matchDirection, .aiProvider, .priceProvider, .askBefore, .autoMatch, .syncSchedule,
            .plaidEnvironment, .networkReach, .repairDeferred, .webhookKind, .auditCategory,
            .auditOutcome,
            .auditPrivacy, .userRole, .dateOrder, .agentState, .requestStatus, .requestMode:
            settingWords
        }
    }

    private var accountWords: [(code: String, words: String)] {
        switch self {
        case .accountType:
            [
                ("checking", "Checking"), ("savings", "Savings"), ("cash", "Cash"),
                ("credit_card", "Credit card"), ("brokerage", "Brokerage"), ("property", "Asset"),
                ("loan", "Loan"), ("category_expense", "Expense category"),
                ("category_income", "Income category"), ("equity", "Equity"),
            ]
        case .assetKind:
            [
                ("house", "House"), ("land", "Land"), ("car", "Car"), ("boat", "Boat"),
                ("rv", "RV"), ("jewelry", "Jewelry"), ("art", "Art & collectibles"),
                ("equipment", "Equipment"), ("other", "Other"),
            ]
        case .holdingsSource:
            [("feed", "from the bank feed"), ("manual", "entered in Purser")]
        case .investmentKind:
            [
                ("brokerage", "Brokerage"), ("stock_plan", "Stock plan"),
                ("traditional_ira", "Traditional IRA"), ("roth_ira", "Roth IRA"),
                ("401k", "401(k) or 403(b)"), ("roth_401k", "Roth 401(k)"), ("hsa", "HSA"),
                ("529", "529 plan"), ("other", "Other"),
            ]
        case .investmentGroup:
            [("brokerage", "Brokerage"), ("retirement", "Retirement"), ("other", "Other")]
        case .taxTreatment:
            [("taxable", "Taxable"), ("tax_deferred", "Tax-deferred"), ("tax_free", "Tax-free")]
        case .feedCostBasis:
            [
                ("total", "the holding's total"), ("per_share", "per share"),
                ("ignore", "not to be used"),
            ]
        case .bankComparison:
            [("pending_inclusive", "incl. pending"), ("posted_only", "posted only")]
        case .lotMethod:
            [("fifo", "First in"), ("lifo", "Last in"), ("hifo", "Highest cost")]
        case .assetValueChange:
            [("revaluation", "Change in value"), ("capital", "Money put in")]
        case .bankProvider:
            [("simplefin", "SimpleFIN"), ("plaid", "Plaid")]
        default: []
        }
    }

    private var transactionWords: [(code: String, words: String)] {
        switch self {
        case .transactionStatus:
            [
                ("expected", "Expected"), ("pending", "Pending"), ("posted", "Posted"),
                ("void", "Void"),
            ]
        case .clearing:
            [("cleared", "Cleared"), ("pending", "Pending"), ("not_cleared", "Not cleared")]
        case .historyChannel:
            [("ui", "Purser UI"), ("mcp", "via MCP"), ("rest", "via the REST API")]
        case .askOutcome:
            [
                ("changed", "changed"), ("unchanged", "already right"),
                ("transfer", "possible transfers"), ("below_confidence", "not sure enough"),
                ("no_answer", "no usable answer"), ("refused", "could not take the answer"),
                ("skipped", "not sent"), ("not_asked", "not asked"),
            ]
        case .fileFormat:
            [
                ("qif", "QIF"), ("quicken", "Quicken"), ("csv", "CSV"), ("ofx", "OFX"),
                ("qfx", "QFX"),
            ]
        case .scheduleStatus:
            [("active", "Active"), ("paused", "Paused"), ("ended", "Ended")]
        case .amountBasis:
            [
                ("fixed", "fixed"), ("last", "last amount"),
                ("rolling_avg_3", "3-payment average"), ("rolling_avg_12", "12-payment average"),
                ("counterparty_balance", "current balance"), ("override", "your amount"),
                ("statement", "statement balance"), ("statement_close", "closed statement"),
                ("cycle_to_date", "spending so far"),
                ("cycle_projection", "next statement (projected)"),
                ("statement_average", "average statement"),
                ("same_cycle_last_year", "same statement last year"),
            ]
        case .estimateBasis:
            [
                ("last", "Last matched amount"), ("rolling_avg_3", "Average of last 3"),
                ("rolling_avg_12", "Average of last 12"),
                ("counterparty_balance", "Pay the other account's balance"),
            ]
        case .paymentAmount:
            [
                ("statement_balance", "Statement balance"), ("cycle_to_date", "Spending so far"),
                ("minimum_due", "Minimum due"), ("fixed", "Fixed amount"),
                ("current_balance", "Current balance"),
            ]
        case .laterEstimate:
            [
                ("statement_average", "Average of past statements"),
                ("same_cycle_last_year", "Same statement last year"), ("fixed", "Fixed amount"),
                ("none", "No estimate"),
            ]
        case .amountType:
            [("fixed", "Fixed"), ("estimated", "Estimated from history")]
        case .dateType:
            [("fixed", "Known recurring date"), ("estimated", "Estimated arrival date")]
        case .amountMatch:
            [
                ("exact", "Exactly the amount above"),
                ("within", "The amount above, give or take"), ("any", "Any amount"),
            ]
        case .payeeMatch:
            [
                ("automatic", "Looks like the payee"), ("contains", "Contains any of"),
                ("equals", "Is exactly"),
            ]
        case .onDifference:
            [
                ("line", "Add it to a line"), ("category", "Put it in its own category"),
                ("ask", "Ask me"),
            ]
        case .certainty:
            [
                ("estimated", "Estimate"), ("confirmed", "Confirmed upcoming"),
                ("pending_review", "Match awaiting review"), ("matched", "Matched actual"),
                ("matched_pending", "Matched pending bank entry"),
            ]
        case .evidenceState:
            [("estimated", "Estimated"), ("confirmed", "Confirmed by evidence")]
        case .evidenceSource:
            [
                ("history", "History"), ("statement", "Statement"), ("payroll", "Payroll"),
                ("invoice", "Invoice"), ("approval", "Approval"), ("user", "User"),
                ("agent", "Agent"), ("other", "Other"),
            ]
        case .budgetPeriod:
            [("monthly", "Monthly"), ("yearly", "Yearly")]
        case .budgetState:
            [
                ("on_track", "On track"), ("over", "Over"), ("projected_over", "Projected over"),
                ("above_plan", "Above plan"),
            ]
        default: []
        }
    }

    private var investmentWords: [(code: String, words: String)] {
        switch self {
        case .assetClass:
            [
                ("us_stocks", "US stocks"), ("international_stocks", "International stocks"),
                ("bonds", "Bonds"), ("cash", "Cash"), ("real_estate", "Real estate"),
                ("commodities", "Commodities"), ("crypto", "Crypto"), ("other", "Other"),
                ("unclassified", "Unclassified"),
            ]
        case .mixOrigin:
            [("manual", "set by you"), ("agent", "set by your agent")]
        case .securityKind:
            [("security", "Stock or fund"), ("crypto", "Crypto")]
        case .lotTerm:
            [("short", "Short"), ("long", "Long"), ("unknown", "Unknown")]
        case .lotStatus:
            [
                ("open", "Open"), ("closed", "Closed"), ("voided", "Voided"),
                ("reversed", "Reversed"),
            ]
        case .acquisition:
            [
                ("buy", "Buy"), ("rsu_vest", "RSU vest"), ("plan_purchase", "Plan purchase"),
                ("espp_purchase", "ESPP purchase"), ("transfer_in", "Transfer in"),
                ("drip", "Dividend reinvestment"), ("gift", "Gift"),
                ("unknown", "Unknown source"),
            ]
        case .lotSelection:
            [
                ("fifo", "First in, first out"), ("lifo", "Last in, first out"),
                ("hifo", "Highest cost first"),
                ("specific", "Lot chosen by name (specific lot)"),
            ]
        case .saleMethod:
            [
                ("fifo", "First bought"), ("hifo", "Highest cost"), ("lifo", "Last bought"),
                ("specific", "Lots named"),
            ]
        case .vestStatus:
            [("scheduled", "Scheduled"), ("vested", "Vested"), ("forfeited", "Forfeited")]
        case .breakdown:
            [
                ("account", "By account"), ("holding", "By holding"),
                ("tax_treatment", "By tax type"), ("asset_class", "By asset class"),
                ("group", "By account group"),
            ]
        case .performanceStep:
            [
                ("joined", "Accounts that joined or left tracking"),
                ("added", "Money you added, less withdrawals"), ("market", "Market gain"),
                ("income", "Dividends and other income"), ("fees", "Fees"),
            ]
        case .chartRange:
            [
                ("1m", "1M"), ("3m", "3M"), ("6m", "6M"), ("ytd", "YTD"), ("1y", "1Y"),
                ("3y", "3Y"), ("5y", "5Y"), ("10y", "10Y"), ("all", "All"),
            ]
        case .chartRangeInWords:
            [
                ("1m", "Past month"), ("3m", "Past 3 months"), ("6m", "Past 6 months"),
                ("ytd", "This year"), ("1y", "Past year"), ("3y", "Past 3 years"),
                ("5y", "Past 5 years"), ("10y", "Past 10 years"), ("all", "All time"),
            ]
        case .chartMode:
            [("price", "Price"), ("growth", "Growth %"), ("value", "My value")]
        case .unknownFigure:
            [
                ("nothing_invested", "nothing was invested"),
                ("no_rate", "no rate fits these amounts"),
                ("value_wiped_out", "the value fell to zero"),
                ("no_value", "no value in this period"),
                ("no_provider", "no market-data provider"),
                ("pending", "still fetching its prices"), ("no_closes", "no prices that early"),
                ("no_total_return", "no dividend data for a day"), ("no_basis", "no cost basis"),
                ("no_target", "no target mix for this scope"),
                ("no_class_benchmark", "a class in the target has no ETF"),
                ("scope_only", "the target mix compares the whole scope"),
            ]
        case .loanKind:
            [
                ("mortgage", "Mortgage"), ("heloc", "HELOC"), ("home_equity", "Home equity"),
                ("auto", "Auto"), ("student", "Student"), ("personal", "Personal"),
                ("other", "Other"),
            ]
        case .paymentFrequency:
            [
                ("monthly", "Monthly"), ("semimonthly", "Twice a month"),
                ("biweekly", "Every two weeks"), ("weekly", "Weekly"),
            ]
        case .interestMethod:
            [
                ("monthly", "Monthly, on the balance"), ("daily_simple", "Daily simple interest"),
                ("semiannual_compound", "Compounded semi-annually"),
            ]
        case .rateType:
            [("fixed", "Fixed"), ("adjustable", "Adjustable")]
        case .loanCurve:
            [
                ("history", "Recorded"), ("scheduled", "Your schedule"),
                ("required", "Required payments"), ("what_if", "What-if"),
                ("original", "Original schedule"),
            ]
        default: []
        }
    }

    private var settingWords: [(code: String, words: String)] {
        switch self {
        case .attentionSort:
            [
                ("oldest", "Oldest first"), ("confidence", "Strongest first"),
                ("difference", "Largest difference first"),
            ]
        case .ruleType:
            [
                ("categorize", "Categorize"), ("rename", "Rename payee"),
                ("transfer_link", "Link transfers"),
            ]
        case .ruleState:
            [
                ("active", "Active"), ("draft", "Draft"), ("disabled", "Paused"),
                ("archived", "Deleted"),
            ]
        case .matchField:
            [
                ("payee_or_description", "payee or bank text"), ("payee", "payee"),
                ("description", "bank text"),
            ]
        case .matchMode:
            [("prefix", "starts with"), ("contains", "contains"), ("equals", "is")]
        case .direction:
            [("debit", "Money out"), ("credit", "Money in")]
        case .matchDirection:
            [("debit", "money out (buys)"), ("credit", "money in (sells)")]
        case .aiProvider:
            [
                ("none", "none (off)"), ("local", "Local model (OpenAI-compatible)"),
                ("openai", "Hosted OpenAI-compatible service"), ("anthropic", "Anthropic"),
            ]
        case .priceProvider:
            [
                ("none", "None"), ("tiingo", "Tiingo (end-of-day)"),
                ("eodhd", "EODHD (end-of-day)"), ("coinbase", "Coinbase"),
            ]
        case .askBefore:
            [
                ("never", "Off: agents make these changes without asking (default)"),
                ("when_supported", "Ask when the agent's app can; otherwise go ahead"),
                ("always", "Always ask; refuse the change when the app cannot ask"),
            ]
        case .autoMatch:
            [
                ("when_certain", "Match on its own when certain"),
                ("recommend", "Recommend (needs approval)"),
            ]
        case .syncSchedule:
            [
                ("hourly", "Every hour"), ("every_6h", "Every 6 hours"),
                ("every_12h", "Every 12 hours"), ("daily", "Once daily at…"),
            ]
        case .plaidEnvironment:
            [("sandbox", "Sandbox"), ("production", "Production")]
        case .networkReach:
            [
                ("this_machine", "this machine only"), ("home_network", "your home network"),
                ("reverse_proxy", "a reverse proxy"), ("unknown", "not reported"),
            ]
        case .repairDeferred:
            [
                ("rate_budget", "today's fetch budget is spent"),
                ("fetch_error", "the fetch failed"),
            ]
        case .webhookKind:
            [("generic", "Webhook"), ("openclaw", "OpenClaw")]
        case .auditCategory:
            [
                ("sharing", "Data shared"), ("changes", "Changes made"),
                ("access", "Access & permissions"), ("technical", "Technical activity"),
            ]
        case .auditOutcome:
            [
                ("shared", "Returned by Purser"), ("empty", "No matching records"),
                ("denied", "Denied"), ("failed", "Failed"), ("uncertain", "Delivery uncertain"),
                ("legacy", "Historical entry"), ("changed", "Changed"),
            ]
        case .auditPrivacy:
            [
                ("requested", "Privacy used (fields withheld on request)"),
                ("identifiable", "Identifiable data returned"),
            ]
        case .userRole:
            [("member", "member"), ("admin", "admin")]
        case .dateOrder:
            [("mdy", "MM/DD/YYYY"), ("dmy", "DD/MM/YYYY")]
        case .agentState:
            [
                ("never", "Not connected"), ("disconnected", "Not connected"),
                ("connected", "Connected"),
            ]
        case .requestStatus:
            [
                ("queued", "Queued"), ("claimed", "Working"), ("answered", "Answered"),
                ("expired", "Expired"), ("cleared", "Cleared"),
            ]
        case .requestMode:
            [("question", "Ask"), ("change", "Have it change something")]
        default: []
        }
    }
}
