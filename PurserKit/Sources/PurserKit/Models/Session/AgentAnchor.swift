/// What a question to the agent is about: the selected row, or the page.
public struct AgentAnchor: Hashable, Sendable {
    /// Its name for the person: "Everyday Checking".
    public let label: String
    /// The server's `Anchor`, `["kind": "account", "account_id": …]`.
    public let anchor: JSONValue

    public init(label: String, anchor: JSONValue) {
        self.label = label
        self.anchor = anchor
    }
}
