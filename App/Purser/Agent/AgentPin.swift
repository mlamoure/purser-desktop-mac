import AppKit
import PurserKit

/// The agent's sign on a row that a recent request is about. A page adds the column to its table:
///
///     AgentPin.column(session: context.session) { $0.agent.pins.thread(ofTransaction: $1.id) }
///         label: { $0.payee }
///
/// and reads its rows again when `session.agent.pins` changes.
@MainActor
enum AgentPin {
    static let columnID = "agent"

    static func column<Row>(
        session: AppSession, thread: @escaping (AppSession, Row) -> String?,
        label: @escaping (Row) -> String
    ) -> TableColumn<Row> {
        var column = TableColumn<Row>(columnID, "Agent", kind: .mark) { row in
            guard thread(session, row) != nil else { return CellContent() }
            return CellContent(image: image, help: "Open agent request about \(label(row))")
        }
        column.isPrinted = false
        column.onClick = { row in
            if let id = thread(session, row) { open(id, in: NSApp.keyWindow ?? NSApp.mainWindow) }
        }
        return column
    }

    /// The window's pane shows the request. The row keeps the selection and the keyboard.
    static func open(_ thread: String, in window: NSWindow?) {
        (window?.windowController as? MainWindowController)?.agentPane?.show(thread: thread)
    }

    private static let image: NSImage? = NSImage(
        systemSymbolName: AgentSymbols.standard, accessibilityDescription: "Agent request")?
        .withSymbolConfiguration(.init(paletteColors: [.systemIndigo]))
}
