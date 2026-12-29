import AppKit
import Testing

@testable import PurserKit

/// Import Lots as a sheet, on a window that is never on the screen.
@MainActor @Suite(.serialized) struct LotImportSheetTests {
    private static let taxable = "285376b8-fb4e-53ed-8bb5-9dab6baf6652"

    /// A sheet whose preview is ready to go in.
    private func open(
        _ scene: SyntheticScene = .investmentsTax, on window: NSWindow,
        with backend: SyntheticBackend? = nil
    ) async throws -> LotImportModel {
        let session = AppSession(
            connect: ConnectFlow(store: MemoryStore(), openURL: { _ in }),
            synthetic: backend ?? SyntheticBackend(rows: 50, scene: scene),
            preferences: MemoryDefaults())
        session.start()
        await wait("the session") { session.today != nil && session.person != nil }
        let model = try #require(LotImportModel(account: Self.taxable, session: session))
        LotImportSheet.present(model, session: session, in: window)
        model.read(try #require(SyntheticInvestmentsTax.files["lots"]), named: "lots.csv")
        await wait("the preview") { model.canImport }
        window.attachedSheet?.layoutIfNeeded()
        return model
    }

    private func wait(_ what: Comment, until isTrue: () -> Bool) async {
        for _ in 0..<500 where !isTrue() { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(isTrue(), what)
    }

    private func plainWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    /// Return and Enter.
    @Test(arguments: [("\r", UInt16(36)), ("\u{3}", UInt16(76))])
    func aPlainKeyNeverImports(_ characters: String, _ code: UInt16) async throws {
        let window = plainWindow()
        let model = try await open(on: window)
        let sheet = try #require(window.attachedSheet)
        func press() throws {
            let event = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: sheet.windowNumber, context: nil, characters: characters,
                    charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
            if !sheet.performKeyEquivalent(with: event) {
                sheet.firstResponder?.keyDown(with: event)
            }
        }
        #expect(model.importTitle == "Import the Rest" && sheet.defaultButtonCell == nil)
        for _ in 0..<3 {
            try press()
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(!model.isImporting && model.outcome == nil && model.canImport)
        #expect(window.attachedSheet === sheet)
    }

    /// The lots may be in, so a step from before them could take back a part.
    @Test func aSheetClosedWhilePurserIsCheckingLeavesNoStep() async throws {
        let backend = SyntheticBackend(rows: 50, scene: .investmentsTax)
        let usual = try #require(backend.handler(of: "/accounts/{id}/lot-imports"))
        backend.answer("/accounts/\(Self.taxable)/lot-imports") { request in
            if case .data(let data, _) = request.body,
                try Coding.decoder.decode(JSONValue.self, from: data)["dry_run"] == false
            {
                throw PurserError.unreachable("The connection was lost.")
            }
            return try usual(request)
        }
        let pages = AppSession(
            connect: ConnectFlow(store: MemoryStore(), openURL: { _ in }),
            synthetic: SyntheticBackend(rows: 50), preferences: MemoryDefaults())
        let windows = MainWindows(session: pages, start: nil)
        // Every window shows the same account.
        let controllers = (0..<2).map { _ in
            MainWindowController(session: pages, windows: windows, state: WindowState(.overview))
        }
        let all = controllers.compactMap(\.window)
        let model = try await open(on: all[0], with: backend)
        for window in all { window.undoManager?.registerUndo(withTarget: window) { _ in } }
        #expect(all.allSatisfy { $0.undoManager?.canUndo == true })
        model.importNow()
        await wait("the question") { model.isChecking }
        let sheet = try #require(all[0].attachedSheet)
        all[0].endSheet(sheet)
        await wait("the sheet is gone") { all[0].attachedSheet == nil }
        #expect(model.outcome == nil)
        #expect(all.map { $0.undoManager?.canUndo } == [false, false])
    }
}
