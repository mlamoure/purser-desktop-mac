import Foundation

/// A household in another state than the recorded one, for the tests of what a page then says.
public enum SyntheticScene: String, Sendable, CaseIterable {
    /// A new server: no account, no transaction, nothing that waits.
    case empty
    /// Signed in as somebody who is no administrator.
    case member
    /// An administrator whose bank accounts are not mapped and who has no agent.
    case setup
    /// The setup is done, and the bank has brought two more accounts.
    case newAccounts = "new-accounts"
    /// The server cannot answer for the newest transactions. Everything else it can.
    case failedRead = "failed-read"
    /// The connection drops before the server's answer to an import, which goes in.
    case lostImport = "lost-import"
    /// Two more brokerage accounts, with every kind of holding.
    case investments
    /// Those, and a taxable account with lots of every kind.
    case investmentsTax = "investments-tax"
    /// The same, where the connection drops before the server's answer to an import of lots.
    case lostLots = "lost-lots"
    /// A line of credit with an adjustable rate, a loan without terms, and a car whose value is
    /// old.
    case loans
    /// A copy of a server, which asks no bank and calls nobody.
    case inert
}
