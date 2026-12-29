import AppKit
import Testing

@testable import PurserKit

/// The Users and Security panes in a window that is never put on the screen, on synthetic data.
@MainActor @Suite(.serialized) struct AdministratorPanesTests {
    private func session(_ scene: SyntheticScene? = nil) async throws -> AppSession {
        let session = AppSession(
            connect: ConnectFlow(store: MemoryStore(), openURL: { _ in }),
            synthetic: SyntheticBackend(rows: 20, scene: scene), preferences: MemoryDefaults())
        session.start()
        await wait("signed in") { session.person != nil }
        return session
    }

    private func wait(_ what: Comment, until isTrue: () -> Bool) async {
        for _ in 0..<500 where !isTrue() { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(isTrue(), what)
    }

    /// A window with the pane's table or log in the room it has there, and with the keyboard.
    private func window(_ controller: NSViewController, width: CGFloat) -> NSWindow {
        // Its columns take their widths when it is first laid out.
        controller.preferredContentSize = NSSize(width: width, height: 600)
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        window.setContentSize(controller.preferredContentSize)
        // AppKit says that a view appears only in a window on the screen.
        controller.viewWillAppear()
        controller.viewDidAppear()
        window.layoutIfNeeded()
        return window
    }

    private func auditLog(_ session: AppSession) -> (log: AuditLogController, window: NSWindow) {
        let log = SecurityPane(session: session).audit
        return (log, window(log, width: SecurityPaneView.width))
    }

    /// Nothing scrolls sideways.
    private func expectColumnsFit<Row>(_ table: TableController<Row>) {
        let last = table.table.rect(ofColumn: table.table.numberOfColumns - 1).maxX
        let room = table.scrollView.contentView.bounds.width
        #expect(last <= room, "\(last) of \(room)")
    }

    /// Who, and an outcome with one privacy mark after it, are read to their end.
    private func expectWordsFit(
        _ table: TableController<AuditEntry>, _ columns: KeyValuePairs<String, String>
    ) throws {
        for (id, longest) in columns {
            let column = table.table.column(withIdentifier: .init(id))
            var pairs = 0
            for row in 0..<table.table.numberOfRows {
                let view = table.table.view(atColumn: column, row: row, makeIfNecessary: true)
                let cell = try #require(view)
                cell.layoutSubtreeIfNeeded()
                let labels = views(TableLabel.self, in: cell).filter { !$0.string.isEmpty }
                guard labels.count == 2, !labels[1].string.contains(",") else { continue }
                pairs += 1
                let words = labels[1]
                #expect(labels[0].intrinsicContentSize.width <= labels[0].frame.width)
                #expect(words.intrinsicContentSize.width <= words.frame.width, "\(words.string)")
                // Room for the longest, whether or not this row has it.
                let ruler = TableLabel()
                ruler.show(longest, font: .systemFont(ofSize: NSFont.smallSystemFontSize))
                let room = cell.bounds.maxX - words.frame.minX
                #expect(ruler.intrinsicContentSize.width <= room, "\(labels[0].string), \(longest)")
            }
            #expect(pairs > 0)
        }
    }

    private func views<V: NSView>(_ type: V.Type, in view: NSView) -> [V] {
        ((view as? V).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) }
    }

    // MARK: Who sees them

    @Test func onlyAnAdministratorHasThePanes() async throws {
        let member = try await session(.member)
        #expect(member.person?.isAdministrator == false)
        let panes = SettingsRegistry.panes(
            forAdministrator: member.person?.isAdministrator == true)
        #expect(!panes.contains { ["users", "security"].contains($0.id) })
        let administrator = try await session()
        #expect(administrator.person?.isAdministrator == true)
        let all = SettingsRegistry.panes(forAdministrator: true)
        #expect(
            all.filter { $0.id == "users" || $0.id == "security" }.allSatisfy { $0.make != nil })
    }

    // MARK: Users

    @Test func thePeopleAndWhatCanBeDoneWithEach() async throws {
        let session = try await session()
        let pane = UsersPane(session: session)
        let table = pane.table.table
        // As with a mouse, where scroll bars always show and take room.
        table.scrollView.scrollerStyle = .legacy
        let window = window(pane.table, width: 800)
        defer { window.close() }
        pane.model.start()
        await wait("listed") { pane.model.users?.count == 5 }
        pane.table.show(pane.model.users)
        window.layoutIfNeeded()
        #expect(table.statusLine.text == "5 users")
        expectColumnsFit(table)
        func select(_ email: String) throws -> [ListedUser.Action] {
            let user = try #require(pane.model.users?.first { $0.email == email })
            table.select(user.id, scroll: false)
            #expect(pane.table.selected.row == user)
            return pane.actions(for: pane.table.selected.row)
        }
        #expect(pane.actions(for: pane.table.selected.row).isEmpty)
        #expect(try select("sam@example.com") == [.resetPassword])
        #expect(try select("suite.admin@example.com") == [.changePassword])
        #expect(try select("jordan@example.com").contains(.unlinkSignOn))
        #expect(table.statusLine.text.contains("Linked through https://"))
        _ = try select("riley@example.com")
        #expect(table.statusLine.text.contains("one-time code"))
        // Nobody is deleted here.
        #expect(!pane.table.canPerform(.delete))
    }

    // MARK: Security

    @Test func theAuditLogTakesTheKeyboardAndCanBeExported() async throws {
        let session = try await session()
        let (log, window) = auditLog(session)
        defer { window.close() }
        log.table.scrollView.scrollerStyle = .legacy
        let center = CommandCenter()
        await wait("read") { !log.model.entries.isEmpty }
        #expect(window.firstResponder === log.table.table)
        #expect(center.canPerform(.exportFile, from: window))
        #expect(!center.canPerform(.find, from: window))
        await wait("listed") { log.table.rowCount == log.model.entries.count }
        #expect(log.table.statusLine.text.contains("Retention: 90 days."))
        expectColumnsFit(log.table)
        try expectWordsFit(
            log.table, ["who": "Integration", "outcome": "External ids included"])
        // Most of the room is the table's, and the details have enough to be read.
        let heights = try #require(views(NSSplitView.self, in: log.view).first)
            .arrangedSubviews.map(\.frame.height)
        #expect(heights[0] > 250 && heights[1] >= 200, "\(heights)")
        log.viewDidDisappear()
    }

    /// Two people may have one name, so a row has the address and the name.
    @Test func aSignInsAddressAndNameAreReadInFull() async throws {
        let session = try await session()
        let (log, window) = auditLog(session)
        defer { window.close() }
        log.table.scrollView.scrollerStyle = .legacy
        log.model.filter.view = .access
        await wait("sign-ins") {
            !log.model.isReading && log.model.entries.contains { $0.actor.kind == "session" }
                && log.table.rowCount == log.model.entries.count
        }
        window.layoutIfNeeded()
        expectColumnsFit(log.table)
        try expectWordsFit(log.table, ["who": "Suite Admin"])
        log.viewDidDisappear()
    }

    @Test func scrollingBringsOlderEntriesAndRelatedOnesComeAndGo() async throws {
        let session = try await session()
        let (audit, window) = auditLog(session)
        defer { window.close() }
        audit.model.filter.view = .technical
        window.layoutIfNeeded()
        await wait("the first page") { audit.table.rowCount == 50 }
        audit.table.table.scrollRowToVisible(49)
        await wait("older ones") { audit.table.rowCount > 50 }

        audit.model.filter.view = .changes
        await wait("changes") {
            !audit.model.isReading && !audit.model.entries.isEmpty
                && audit.model.entries.allSatisfy { $0.kind == "change" }
        }
        let entry = try #require(audit.model.entries.first { $0.request != nil })
        audit.showRelated(to: try #require(entry.request))
        await wait("related") {
            !audit.model.isReading
                && audit.model.entries.allSatisfy { $0.request == entry.request }
        }
        #expect(audit.model.entries.contains { $0.id == entry.id })
        audit.remove(.request)
        #expect(audit.model.filter.view == .changes && audit.model.filter.tokens.isEmpty)
        audit.viewDidDisappear()
    }

    /// As the history of a transaction leads there.
    @Test func aRequestOpensTheAuditLogAtItsEntries() async throws {
        let session = try await session()
        let made = SecurityPane.make(session)
        let controller = try #require(made as? SettingsPaneController)
        let pane = try #require(controller.landing as? SecurityPane)
        pane.audit.model.start()
        await wait("changes") { !pane.audit.model.entries.isEmpty }
        let request = try #require(pane.audit.model.entries.lazy.compactMap(\.request).first)
        controller.landing?.land(on: request)
        #expect(pane.segment == .audit && pane.audit.model.filter == .related(to: request))
        await wait("the request's own") {
            !pane.audit.model.isReading && !pane.audit.model.entries.isEmpty
                && pane.audit.model.entries.allSatisfy { $0.request == request }
        }
        pane.audit.model.stop()
    }

    @Test func anExportWritesTheServersFile() async throws {
        let session = try await session()
        let (log, window) = auditLog(session)
        defer { window.close() }
        await wait("read") { !log.model.entries.isEmpty }
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).csv")
        defer { try? FileManager.default.removeItem(at: file) }
        log.export(to: file, as: .csv)
        await wait("written") {
            (try? String(contentsOf: file, encoding: .utf8))?  // local file
                .hasPrefix("event_id,at_utc,") == true
        }
        #expect(AuditExportFormat(of: .json) == .json && AuditExportFormat(of: nil) == .csv)
        log.viewDidDisappear()
    }
}
