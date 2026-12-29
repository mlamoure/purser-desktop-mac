/// What a pane asks before a change that takes something away from someone.
public struct SettingsQuestion: Hashable, Sendable {
    public let title: String
    /// What ends, and for whom.
    public let detail: String
    /// The button that does it.
    public let action: String
}
