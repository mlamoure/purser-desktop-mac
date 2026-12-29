import AppKit
import SwiftUI
import Testing

@testable import PurserKit

/// Forms in a view that is never put on the screen.
@MainActor @Suite struct FormSheetTests {
    private static let long = "Value (leave blank to keep current), and then some more words"

    /// The content at the least width it says it can have, which a sheet's window may take.
    private func view(_ content: some View) -> NSView {
        let host = NSHostingController(
            rootView: FormSheet(title: "Title", action: "Save", save: {}) { content })
        let least = host.sizeThatFits(in: NSSize(width: 1, height: 10_000))
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        window.setContentSize(least)
        window.layoutIfNeeded()
        return host.view
    }

    private func fields(in view: NSView) -> [NSTextField] {
        view.subviews.flatMap { view in
            (view as? NSTextField).map { $0.isEditable ? [$0] : [] } ?? fields(in: view)
        }
    }

    private func width(_ words: String) -> CGFloat {
        (words as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width
    }

    /// A field that takes what room there is gives way to the label, never the label to it.
    @Test func aSheetIsAsWideAsItsLongestLabelNeeds() throws {
        let sheet = view(
            Group {
                FormRow(Self.long, field: "a") {
                    TextField("", text: .constant("x")).frame(minWidth: 120, maxWidth: 260)
                }
                FormRow("Short", field: "b") { Text("Value") }
            })
        let field = try #require(fields(in: sheet).first)
        let start = field.convert(field.bounds, to: sheet).minX
        #expect(start >= 20 + width(Self.long), "the label has \(start - 20) points")
        #expect(sheet.frame.width >= start + 120 + 20)
    }

    /// A field's own label is for VoiceOver there: the row says it.
    @Test func aFieldsOwnLabelTakesNoRoomFromTheRow() throws {
        let widths = try ["", "A label of its own"].map { own in
            let sheet = view(
                FormRow("Evidence", field: "a") {
                    TextField(own, text: .constant("x")).frame(width: 260)
                })
            return try #require(fields(in: sheet).first).frame.width
        }
        #expect(widths[0] == widths[1])
    }

    /// Only fields lose theirs: a checkbox's title says what it does.
    @Test(arguments: [false, true]) func aCheckboxKeepsItsTitle(saysItsStyle: Bool) {
        let widths = ["Short", Self.long].map { title in
            let box = Toggle(title, isOn: .constant(true)).fixedSize()
            return view(
                FormRow("Row", field: "a") {
                    if saysItsStyle { box.toggleStyle(.checkbox) } else { box }
                }
            ).frame.width
        }
        #expect(widths[1] > 60 + width(Self.long), "\(widths)")
    }

    // MARK: Return

    /// Presses Return in a sheet at once, as the second press of a double one does.
    private func returnPressed(_ sheet: some View, after wait: Duration = .zero) async throws {
        let window = NSWindow(contentViewController: NSHostingController(rootView: sheet))
        window.isReleasedWhenClosed = false
        window.layoutIfNeeded()
        try await Task.sleep(for: wait)
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: "\r",
                charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        _ = window.performKeyEquivalent(with: event)
        try await Task.sleep(for: .milliseconds(100))
    }

    @Test func returnSavesAForm() async throws {
        var saves = 0
        try await returnPressed(
            FormSheet(title: "Title", action: "Save", save: { saves += 1 }) { Text("Words") })
        #expect(saves == 1)
    }

    @Test func aSecondReturnDoesNotVoid() async throws {
        var voids = 0
        try await returnPressed(VoidSheet(question: "Void it?") { _ in voids += 1 })
        #expect(voids == 0)
        try await returnPressed(
            VoidSheet(question: "Void it?") { _ in voids += 1 },
            after: .seconds(NSEvent.doubleClickInterval + 0.3))
        #expect(voids == 1)
    }

    /// The first field has the keyboard as soon as the sheet is there; the sheet is still not saved by
    /// the Return that opened it, and says when it has gone.
    @Test func aSheetWithAFieldOpensInItAndIsReadFirst() async throws {
        var (saves, ended) = (0, 0)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        FormSheet(
            title: "Title", action: "Save", returnKey: .savesOnceRead, save: { saves += 1 }
        ) {
            TextField("Memo", text: .constant(""))
        }
        .present(in: window) { ended += 1 }
        let sheet = try #require(window.attachedSheet)
        #expect(sheet.initialFirstResponder is NSTextField)
        func pressReturn() throws {
            let event = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: sheet.windowNumber, context: nil, characters: "\r",
                    charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
            _ = sheet.performKeyEquivalent(with: event)
        }
        try pressReturn()
        try await Task.sleep(for: .milliseconds(100))
        #expect(saves == 0 && window.attachedSheet === sheet)
        try await Task.sleep(for: .seconds(NSEvent.doubleClickInterval + 0.3))
        try pressReturn()
        for _ in 0..<40 where ended == 0 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(saves == 1 && ended == 1 && window.attachedSheet == nil)
    }

    @Observable final class Preview {
        var isThere = true
        var saves = 0
        var isStale = false
    }

    /// What a sheet says can change under the second press of a double Return: after a press that
    /// sent nothing, and when its button comes on again.
    @Test(arguments: [true, false]) func aNewPreviewIsReadBeforeReturnSavesIt(afterAPress: Bool)
        async throws
    {
        let preview = Preview()
        preview.isStale = afterAPress
        func isReady(_: FormState) -> Bool { preview.isThere }
        func save() throws {
            if preview.isStale {
                preview.isStale = false
                throw CancellationError()
            }
            preview.saves += 1
        }
        let sheet = FormSheet(
            title: "Title", action: "Save", isReady: isReady, returnKey: .savesOnceRead, save: save
        ) { Text("Words") }
        let window = NSWindow(contentViewController: NSHostingController(rootView: sheet))
        window.isReleasedWhenClosed = false
        window.layoutIfNeeded()
        func pressReturn() async throws {
            let event = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: "\r",
                    charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
            _ = window.performKeyEquivalent(with: event)
            try await Task.sleep(for: .milliseconds(100))
        }
        let once = Duration.seconds(NSEvent.doubleClickInterval + 0.3)
        try await Task.sleep(for: once)
        if afterAPress {
            try await pressReturn()
            #expect(!preview.isStale)
        } else {
            preview.isThere = false
            try await Task.sleep(for: .milliseconds(100))
            preview.isThere = true
            try await Task.sleep(for: .milliseconds(100))
        }
        try await pressReturn()
        #expect(preview.saves == 0)
        try await Task.sleep(for: once)
        try await pressReturn()
        #expect(preview.saves == 1)
    }

    enum Refused: CaseIterable { case atOnce, later, aPassword, aFieldThatIsMadeAgain }

    /// Its last field is made again when it is refused, as one is whose choice depends on the answer.
    private struct Refusable: View {
        let refused: Refused
        let answer: () async throws -> Void
        @State private var count = 0

        private func save() async throws {
            do { try await answer() } catch {
                count += 1
                throw error
            }
        }

        var body: some View {
            FormSheet(title: "Title", action: "Save", save: save) {
                FormRow("First", field: "a") {
                    TextField("", text: .constant("x")).frame(width: 200)
                }
                FormRow("Second", field: "b") {
                    if refused == .aPassword {
                        SecureField("", text: .constant("y")).frame(width: 200)
                    } else {
                        TextField("", text: .constant("y")).frame(width: 200)
                            .id(refused == .aFieldThatIsMadeAgain ? count : 0)
                    }
                }
            }
        }
    }

    /// The field that was being typed in has the keyboard again once the server has refused, or the
    /// first one where it is gone.
    @Test(arguments: Refused.allCases) func aRefusalLeavesTheKeyboardInTheForm(_ refused: Refused)
        async throws
    {
        var saves = 0
        func save() async throws {
            saves += 1
            if refused == .later { try await Task.sleep(for: .milliseconds(300)) }
            throw FieldProblem("b", "The code is wrong.")
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let sheet = Refusable(refused: refused, answer: save).present(in: window)
        sheet.layoutIfNeeded()
        func typing() -> Int? {
            let editor = sheet.firstResponder as? NSText
            let field = editor?.delegate as? NSTextField ?? sheet.firstResponder as? NSTextField
            return fields(in: sheet.contentView!).firstIndex { $0 === field }
        }
        let second = try #require(fields(in: sheet.contentView!).last)
        #expect(sheet.makeFirstResponder(second) && typing() == 1)
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: sheet.windowNumber, context: nil, characters: "\r",
                charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        _ = sheet.performKeyEquivalent(with: event)
        #expect(await happens { saves == 1 })
        let place = refused == .aFieldThatIsMadeAgain ? 0 : 1
        #expect(
            await happens(within: .seconds(5)) { typing() == place },
            "\(String(describing: sheet.firstResponder))")
        try await Task.sleep(for: .milliseconds(200))
        #expect(typing() == place, "it stays there")
        window.endSheet(sheet)
    }

    @Test func returnNeverSavesWhatNeedsAClick() async throws {
        var saves = 0
        func save() { saves += 1 }
        let sheet = FormSheet(title: "Title", action: "Save", returnKey: .none, save: save) {
            Text("Words")
        }
        try await returnPressed(sheet, after: .seconds(NSEvent.doubleClickInterval + 0.3))
        #expect(saves == 0)
    }

    /// The review of a posted row's edit, with a match that it removes or without one.
    @Test(arguments: [false, true]) func aReviewIsReadBeforeReturnSavesIt(
        _ removesMatch: Bool
    ) async throws {
        let matches: JSONValue =
            removesMatch
            ? [["id": "m1", "kind": "transfer_match", "transaction_ids": ["t1"]]] : []
        let preview: JSONValue = [
            "preview_token": "token-1", "remove_matches": matches, "affected": [],
            "deltas": [["account": "assets.checking", "amount": "-1.0000", "currency": "USD"]],
        ]
        let review = PostedReview(
            try Coding.decoder.decode(EditPreview.self, from: Coding.encoder.encode(preview)),
            of: "t1", body: [:], memo: nil,
            in: RegisterContext(
                accountPath: "assets.checking", currency: "USD", hasFeed: true,
                names: PathNames([(path: "assets.checking", name: "Everyday Checking")]),
                values: Values(locale: Locale(identifier: "en_US"), timeZone: .gmt),
                today: LedgerDay("2026-12-13")))
        #expect(review.removals.isEmpty == !removesMatch)
        var edits = 0
        try await returnPressed(ReviewSheet(review: review) { edits += 1 })
        #expect(edits == 0)
        try await returnPressed(
            ReviewSheet(review: review) { edits += 1 },
            after: .seconds(NSEvent.doubleClickInterval + 0.3))
        #expect(edits == (removesMatch ? 0 : 1))
    }

    /// It opens after the Return that matched a row.
    @Test func aSecondReturnTeachesAScheduleNothing() async throws {
        var (added, closed) = (0, 0)
        for wait in [Duration.zero, .seconds(NSEvent.doubleClickInterval + 0.3)] {
            try await returnPressed(
                BankTextPopover(text: "RENT 4411") { _ in
                    added += 1
                } close: {
                    closed += 1
                },
                after: wait)
        }
        #expect(added == 0 && closed == 2)
    }
}
