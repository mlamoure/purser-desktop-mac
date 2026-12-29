import AppKit
import PurserAPI
import SwiftUI
import Synchronization
import Testing

@testable import PurserKit

/// What the sheets that write money send, in windows that are never put on the screen.
@MainActor @Suite(.serialized) struct AccountMoneyTests {
    /// The synthetic household, which keeps what it was asked to change and can wait with it.
    private final class Household: PurserBackend {
        struct State {
            var sent: [(path: String, body: JSONValue)] = []
            var isHeld = false
        }
        let state = Mutex(State())
        let synthetic = SyntheticBackend(rows: 60)

        func send(_ request: APIRequest) async throws -> APIAnswer {
            if request.method == "POST" {
                state.withLock { $0.sent.append((request.path, request.json)) }
                while request.json["dry_run"] == false, state.withLock(\.isHeld) {
                    try await Task.sleep(for: .milliseconds(5))
                }
            }
            return try await synthetic.send(request)
        }

        func bodies(dryRun: Bool) -> [JSONValue] {
            state.withLock(\.sent).map(\.body).filter { $0["dry_run"] == .bool(dryRun) }
        }
    }

    private static let joint = "3b757044-261b-4b31-80ae-4b4b14405c46"
    private static let brokerage = "19e8165c-eaee-43a2-b269-8cd340abe90a"
    private let household = Household()
    private let window = MainWindow(
        contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled],
        backing: .buffered, defer: true)

    init() { window.isReleasedWhenClosed = false }

    private func writer(_ account: String) -> AccountWriter {
        AccountWriter(
            account: account, client: PurserClient(household),
            reads: Reads(backend: household, socket: nil))
    }

    private func present(_ sheet: some View, locale: String = "en_US") throws -> NSWindow {
        let values = Values(locale: Locale(identifier: locale), timeZone: .gmt)
        sheet.environment(\.values, values).present(in: window)
        let sheet = try #require(window.attachedSheet)
        sheet.layoutIfNeeded()
        return sheet
    }

    private func fields<Field: NSView>(_: Field.Type, in view: NSView?) -> [Field] {
        (view?.subviews ?? []).flatMap { ($0 as? Field).map { [$0] } ?? fields(Field.self, in: $0) }
    }

    private func press(
        _ key: String, _ modifiers: NSEvent.ModifierFlags = [], in sheet: NSWindow
    ) throws {
        let code: UInt16 = key == "\r" ? 36 : key == "\u{1b}" ? 53 : 0
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                windowNumber: sheet.windowNumber, context: nil, characters: key,
                charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
        if !sheet.performKeyEquivalent(with: event) { sheet.firstResponder?.keyDown(with: event) }
    }

    private func type(_ text: String, in field: AmountField) {
        field.stringValue = text
        field.textDidChange(
            Notification(name: NSText.didChangeNotification, object: NSTextView()))
    }

    private let once = Duration.seconds(NSEvent.doubleClickInterval + 0.3)

    // MARK: Cash

    /// Return takes the figure the date field still holds back, so the day it then has was never
    /// previewed.
    @Test func returnNeverReconcilesCashToADayNobodySawThePreviewOf() async throws {
        let writer = writer(Self.brokerage)
        let account = try await writer.settings()
        var said: [String] = []
        let sheet = try present(
            CashReconcileSheet(
                account: account, today: try #require(LedgerDay("2026-12-26")), writer: writer,
                names: PathNames([] as [Components.Schemas.AccountOut]), window: window,
                say: { said.append($0) }))
        type("25.00", in: try #require(fields(AmountField.self, in: sheet.contentView).first))
        #expect(await happens { household.bodies(dryRun: true).count == 1 })
        try await Task.sleep(for: once)
        let date = try #require(fields(DateField.self, in: sheet.contentView).first)
        sheet.makeFirstResponder(date)
        try press("1", in: sheet)
        #expect(date.value.iso == "2026-12-26", "the field holds the figure back")
        try press("\r", in: sheet)
        #expect(await happens { household.bodies(dryRun: true).count == 2 })
        let first = household.bodies(dryRun: true)
        #expect(first.map { $0["as_of"] } != [first[0]["as_of"], first[0]["as_of"]])
        try await Task.sleep(for: .milliseconds(100))
        #expect(household.bodies(dryRun: false).isEmpty)
        #expect(window.attachedSheet === sheet && said.isEmpty)
        // The new preview has just come: the second press of a double Return approves nothing.
        try press("\r", in: sheet)
        try await Task.sleep(for: .milliseconds(100))
        #expect(household.bodies(dryRun: false).isEmpty)
        #expect(window.attachedSheet === sheet && said.isEmpty)
        // Once it can have been read, the same key makes it.
        try await Task.sleep(for: once)
        try press("\r", in: sheet)
        #expect(await happens { window.attachedSheet == nil })
        let made = household.bodies(dryRun: false)
        #expect(made.count == 1 && made.first?["as_of"] == first.last?["as_of"])
        #expect(said.count == 1)
    }

    // MARK: Reconcile

    @Test func aStatementBalanceIsTypedAsTheMacWritesIt() async throws {
        let writer = writer(Self.joint)
        let model = ReconcileModel(
            try await writer.settings(), writer: writer,
            today: try #require(LedgerDay("2026-12-26")), pause: .zero)
        let sheet = try present(
            ReconcileSheet(
                model: model, today: try #require(LedgerDay("2026-12-26")), window: window,
                say: { _ in }), locale: "de_DE")
        #expect(await happens { model.isCurrent })
        model.target = .statement
        #expect(await happens { !fields(AmountField.self, in: sheet.contentView).isEmpty })
        type("14.319,49", in: try #require(fields(AmountField.self, in: sheet.contentView).first))
        #expect(await happens { model.isCurrent })
        #expect(household.bodies(dryRun: true).last?["statement_balance"] == "14319.49")
        #expect(model.isSame)
        window.endSheet(sheet)
    }

    // MARK: Another way to finish a sheet

    /// Once it is on its way it cannot be called back, so the sheet stays until it is known.
    @Test func aSheetStaysWhileItsOtherActionIsOnItsWay() async throws {
        var isHeld = true
        var made = 0
        let sheet = try present(
            FormSheet(title: "Title", action: "Done", save: { made += 100 }) {
                SheetAction("Record") {
                    while isHeld { try await Task.sleep(for: .milliseconds(5)) }
                    made += 1
                    throw FieldProblem("none", "The server said no.")
                }
                .keyboardShortcut("r")
            })
        try await Task.sleep(for: .milliseconds(100))
        try press("r", .command, in: sheet)
        try await Task.sleep(for: .milliseconds(100))
        try press("\u{1b}", in: sheet)
        try press("\r", in: sheet)
        try await Task.sleep(for: .milliseconds(200))
        #expect(window.attachedSheet === sheet && made == 0)
        isHeld = false
        #expect(await happens { made == 1 })
        try await Task.sleep(for: .milliseconds(100))
        #expect(window.attachedSheet === sheet, "a refusal keeps it open")
        try press("\u{1b}", in: sheet)
        #expect(await happens { window.attachedSheet == nil })
    }
}
