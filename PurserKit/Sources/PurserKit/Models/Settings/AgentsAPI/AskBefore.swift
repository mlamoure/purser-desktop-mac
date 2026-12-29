import Foundation

/// Settings › Agents & API › Ask Me Before, in the web's words.
public enum AskBefore {
    public static let choices = ["never", "when_supported", "always"]

    public static let what =
        "A confirmation step for four changes an agent can make: closing a hand-valued asset, "
        + "posting a reconciliation adjustment, setting or removing a starting balance, and "
        + "replacing the active budget. When it is on, Purser pauses the change and your agent's "
        + "app shows you the figure and asks yes or no; saying no writes nothing. It also asks "
        + "which account you meant when a name matches more than one."
    public static let isOff =
        "It is off unless you turn it on, and most households leave it off: every change an agent "
        + "makes is in the audit log and can be reversed."
    /// What the choice depends on, behind the disclosure.
    public static let details = [
        "Purser cannot show you a question itself: the agent's app has to. The MCP feature for "
            + "this is called elicitation, and the setting does something only when both of these "
            + "are true of the app your agent runs in:",
        "• it supports elicitation (look for “MCP elicitation” in the app's documentation), and",
        "• it connects with MCP version 2026-07-28 or later. An older app cannot be asked even if "
            + "it supports elicitation, because the question travels in the reply to the agent's "
            + "call.",
        "Many apps do neither yet, and an agent that runs with nobody at the keyboard (a "
            + "scheduled job, a background runtime) has no one to ask. For such an app, “Ask when "
            + "the agent's app can” changes nothing: the agent goes ahead. “Always ask” refuses "
            + "those four changes from it, with a message that says where you can make the change "
            + "yourself.",
        "To see which happened, open the call in the audit log: it records whether the question "
            + "went out, what the app answered, or that the app could not ask.",
        "It is a courtesy, not a lock: the answer is whatever the app reports, and Purser cannot "
            + "see who gave it. To limit what an agent can do, give it a read-only token.",
    ]
}
