import AppKit
import SwiftUI
import Testing

@testable import PurserKit

/// Settings' General, Agents & API and Devices in a window that is never put on the screen.
@MainActor @Suite struct SettingsPaneTests {
    private func session(_ person: SyntheticSettings.Person = .administrator) async -> AppSession {
        let session = AppSession(
            options: LaunchOptions(environment: ["PURSER_SYNTHETIC": "1"]), openURL: { _ in })
        session.synthetic?.answerSettings(person)
        session.start()
        await wait("knows who is signed in") { session.person != nil }
        return session
    }

    private func wait(_ what: Comment, until isTrue: () -> Bool) async {
        #expect(await happens(isTrue), what)
    }

    /// The pane in a window of its own, laid out.
    private func show(_ controller: NSViewController) -> NSWindow {
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        controller.view.layoutSubtreeIfNeeded()
        return window
    }

    // MARK: Who sees what

    @Test func aMemberHasTheirAccountTheirTokensAndTheAgent() async {
        let session = await session(.member)
        let agents = AgentsAPIPane(session: session)
        #expect(agents.segments == [.tokens, .integration])
        let general = GeneralPane(session: session)
        general.follow(true)
        agents.follow(true)
        await wait("reads the account") {
            general.account.hasPassword != nil && agents.tokens.model.tokens != nil
        }
        // The server refuses its settings and its events to a member, so the app does not ask.
        #expect(general.settings.settings == nil && general.settings.problem == nil)
        #expect(agents.events.model.webhooks == nil && agents.events.model.webhooksProblem == nil)
        let devices = DevicesPane(session: session)
        #expect(!devices.table.table.columns.contains { $0.id == "user" })
        let ids = SettingsRegistry.panes(forAdministrator: false).map(\.id)
        #expect(ids.contains("general") && ids.contains("agents") && ids.contains("devices"))
    }

    @Test func anAdministratorHasEverySegmentAndEveryUsersDevices() async {
        let session = await session()
        #expect(AgentsAPIPane(session: session).segments == AgentsAPIPane.Segment.allCases)
        let devices = DevicesPane(session: session)
        #expect(devices.table.table.columns.contains { $0.id == "user" })
    }

    /// Tab goes to what came into a pane after it opened, in every pane.
    @Test func theWindowKeepsTheOrderOfItsViews() async throws {
        let settings = SettingsWindowController(session: await session())
        settings.fill()
        let window = try #require(settings.window)
        #expect(window.autorecalculatesKeyViewLoop)
        for id in ["agents", "connections", "general"] {
            settings.select(pane: id, row: nil)
            #expect(window.autorecalculatesKeyViewLoop, "\(id)")
        }
    }

    // MARK: Edit › Delete

    @Test func deleteActsOnTheSelectedRow() async throws {
        let session = await session()
        let pane = DevicesPane(session: session)
        pane.model.start()
        await wait("reads the devices") { pane.model.devices != nil }
        let window = show(pane.table)
        defer { window.close() }
        pane.table.show(pane.model.devices)
        var ended: [String] = []
        pane.table.onDelete = { ended.append($0.id) }
        #expect(!pane.table.canPerform(.delete))
        let device = try #require(pane.model.devices?.last)
        pane.table.table.select(device.id, scroll: false)
        #expect(pane.table.selected.row == device)
        #expect(pane.table.canPerform(.delete) && !pane.table.canPerform(.newWindow))
        pane.table.perform(.delete)
        #expect(ended == [device.id])

        // The row is gone, and with it what the command would act on.
        pane.table.show(pane.model.devices?.dropLast())
        #expect(pane.table.selected.row == nil && !pane.table.canPerform(.delete))
    }

    @Test func aWebhookThatIsOffCannotBeTurnedOff() async throws {
        let session = await session()
        let pane = AgentsAPIPane(session: session).events
        pane.model.start()
        await wait("reads the webhooks") { pane.model.webhooks != nil }
        let hook = try #require(pane.model.webhooks?.first { $0.isOn })
        #expect(pane.webhooks.canDelete(hook))
        #expect(pane.commands(for: hook).map(\.title).last == "Turn Off…")
        try await pane.model.turn(hook, on: false)
        await wait("is off") { pane.model.webhooks?.first { $0.id == hook.id }?.isOn == false }
        let off = try #require(pane.model.webhooks?.first { $0.id == hook.id })
        #expect(!pane.webhooks.canDelete(off))
        #expect(pane.commands(for: off).map(\.title).last == "Turn On")
    }

    @Test func voiceOverReadsAWholeRow() {
        struct Line: Identifiable, Equatable { let id: String }
        let columns = [
            TableColumn<Line>("address", "Address") { CellContent($0.id, secondary: "every day") },
            TableColumn<Line>("note", "Note") { _ in CellContent("") },
            TableColumn<Line>("state", "State") { _ in CellContent("on") },
        ]
        let said = PaneTable<Line>.words(for: Line(id: "https://a.example.com"), in: columns)
        #expect(said == "https://a.example.com, every day; State on")
    }

    // MARK: Secrets

    @Test func aTokensValueIsGoneOnceItsSheetIsDone() {
        let shown = ShownToken(OneTimeToken(value: "purser-example-value"))
        #expect(shown.value?.value == "purser-example-value")
        #expect(!String(reflecting: shown.value).contains("example"))
        shown.forget()
        #expect(shown.value == nil)
    }

    @Test func aSecretIsCopiedWithTheMarkClipboardManagersRespect() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        CopyButton.copy("purser-example-value", isSecret: true, to: pasteboard)
        #expect(pasteboard.string(forType: .string) == "purser-example-value")
        #expect(pasteboard.types?.contains(CopyButton.concealed) == true)
        CopyButton.copy("https://purser.example.com/mcp", isSecret: false, to: pasteboard)
        #expect(pasteboard.types?.contains(CopyButton.concealed) == false)
    }

    /// What the system would write to disk to bring a window back holds none of the token.
    @Test func aWindowWithASecretIsNeverRestored() async throws {
        let session = await session()
        let settings = ServerSettingsModel(session: session)
        settings.start()
        await wait("knows the address") { settings.network != nil }
        let window = show(
            NSHostingController(
                rootView: OneTimeTokenSheet(
                    shown: ShownToken(OneTimeToken(value: "purser-example-value")),
                    settings: settings)))
        defer { window.close() }
        window.keepOffDisk()
        #expect(!window.isRestorable)
        let coder = NSKeyedArchiver(requiringSecureCoding: false)
        window.contentView?.encodeRestorableState(with: coder)
        coder.finishEncoding()
        #expect(coder.encodedData.range(of: Data("purser-example-value".utf8)) == nil)
        #expect(!SettingsWindowController(session: session).window!.isRestorable)
    }

    // MARK: Changes

    @Test func changesOfOneControlGoInOrderAndTheLastOnesProblemStays() async {
        let write = SettingWrite()
        var done: [Int] = []
        write.send {
            try await Task.sleep(for: .milliseconds(50))
            done.append(1)
            throw FieldProblem("days", "The first was refused.")
        }
        write.send { done.append(2) }
        await wait("sends both") { !write.isSending }
        #expect(done == [1, 2] && write.problem == nil)
        write.send { throw FieldProblem("days", "Whole days only.") }
        await wait("is refused") { !write.isSending }
        #expect(write.problem == "Whole days only.")
        write.clear()
        #expect(write.problem == nil)
    }

    @Test func aTypedZoneIsSentOnceAndEscapeBringsBackWhatApplies() {
        let field = TimeZoneField(zone: "UTC")
        let content = NSViewController()
        content.view = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 60))
        field.frame = NSRect(x: 10, y: 10, width: 240, height: 26)
        content.view.addSubview(field)
        let window = show(content)
        defer { window.close() }
        func type(_ text: String) {
            window.makeFirstResponder(field)
            field.currentEditor()?.string = text
        }
        var sent: [String] = []
        field.onCommit = { sent.append($0) }
        type("america/new_york")
        window.makeFirstResponder(nil)
        #expect(sent == ["America/New_York"] && field.stringValue == "America/New_York")
        type("Nowhere")
        field.cancelOperation(nil)
        window.makeFirstResponder(nil)
        #expect(field.stringValue == "UTC")
        sent = []
        type("  ")
        window.makeFirstResponder(nil)
        #expect(sent.isEmpty && field.stringValue == "UTC")
    }
}
