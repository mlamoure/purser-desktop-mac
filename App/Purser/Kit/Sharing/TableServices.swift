import AppKit

// The Services menu: a service that takes text gets the selected rows as Copy has them. Purser
// offers no service of its own.

extension TableHosting {
    static var sentTypes: [NSPasteboard.PasteboardType] { [.string, .tabularText] }

    /// Whether a service that takes `sent` and gives nothing back can have the selection.
    func canSend(
        _ sent: NSPasteboard.PasteboardType?, returning: NSPasteboard.PasteboardType?
    ) -> Bool {
        guard returning == nil, let sent else { return false }
        return Self.sentTypes.contains(sent) && choices?.canCopy == true
    }

    func send(to board: NSPasteboard, _ types: [NSPasteboard.PasteboardType]) -> Bool {
        let types = Self.sentTypes.filter(types.contains)
        guard !types.isEmpty, let text = choices?.copiedText else { return false }
        board.clearContents()
        return types.allSatisfy { board.setString(text, forType: $0) }
    }
}
