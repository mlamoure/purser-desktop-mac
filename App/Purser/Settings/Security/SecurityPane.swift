import AppKit
import PurserKit
import SwiftUI

/// Settings › Security: the server's security settings, and in a second segment its audit log. Only
/// administrators have it.
@MainActor @Observable final class SecurityPane: RowLanding {
    enum Segment: String, CaseIterable {
        case security = "Security"
        case audit = "Audit Log"
    }

    var segment = Segment.security

    @ObservationIgnored let session: AppSession
    @ObservationIgnored let model: SecurityModel
    @ObservationIgnored let audit: AuditLogController
    @ObservationIgnored let place = PanePlace()
    @ObservationIgnored var alerts = PaneAlerts()

    init(session: AppSession) {
        self.session = session
        model = SecurityModel(session: session)
        audit = AuditLogController(session: session)
    }

    static func make(_ session: AppSession) -> NSViewController {
        let pane = SecurityPane(session: session)
        return SettingsPaneController(
            place: pane.place, landing: pane,
            follow: { $0 ? pane.model.start() : pane.model.stop() },
            content: SecurityPaneView(pane: pane))
    }

    /// The Overview names a segment; a change's history names the request that made it.
    func land(on row: String) {
        switch row {
        case "security": segment = .security
        case "audit": segment = .audit
        default:
            segment = .audit
            audit.showRelated(to: row)
        }
    }

    // MARK: Its sheets

    func recordKey() {
        guard let window = place.window else { return }
        Task { [weak self, model] in
            do {
                // Nil when it was confirmed meanwhile; the pane then says so.
                if let key = try await model.readKey() { self?.show(key, in: window) }
            } catch is CancellationError {
            } catch {
                if self?.place.window === window { Alerts.show(error, in: window) }
            }
        }
    }

    /// The sheet holds the key, and lets go of it when it closes.
    func show(_ key: EncryptionKey, in window: NSWindow) {
        // Signed out while the server sent it: Settings no longer has this pane. Or the button was
        // pressed twice.
        guard place.window === window, window.attachedSheet == nil else { return }
        EncryptionKeySheet(shown: ShownSecret(key)) { [model] in
            try await model.confirmKeyStored()
        }
        .presentPrivately(EncryptionKeySheet.title, in: window)
    }

    func changeSignOn() {
        guard let window = place.window, let settings = model.settings else { return }
        SignOnSheet(settings: settings.signOn) { [weak self] in try await self?.save($0) }
            .presentPrivately(SignOnSheet.title, in: window)
    }

    func save(_ draft: SignOnDraft) async throws {
        if let problem = draft.secretProblem { throw FieldProblem("oidc_client_secret", problem) }
        try await confirm(draft.question, in: place.window)
        try await model.save(draft)
    }

    // MARK: The limits

    func set(_ limit: SessionLimit, typed: String) async throws {
        try await confirm(model.question(limit, typed: typed), in: place.questionWindow)
        try await model.set(limit, typed: typed)
    }

    /// Goes on only when the person says yes. Where nobody can be asked, nothing changes.
    private func confirm(_ question: SettingsQuestion?, in window: NSWindow?) async throws {
        guard let question else { return }
        guard let window, await alerts.confirm(question, window) else {
            throw CancellationError()
        }
    }
}

struct SecurityPaneView: View {
    /// What the audit log's columns need. Both segments have it, so that the window keeps its place.
    static let width: CGFloat = 1070

    @Bindable var pane: SecurityPane

    var body: some View {
        VStack(spacing: 10) {
            Picker("Security views", selection: $pane.segment) {
                ForEach(SecurityPane.Segment.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier("security.segments")
            .padding(.top, 12)
            switch pane.segment {
            case .security:
                PaneScroll(width: Self.width) { SecurityForm(pane: pane) }
            case .audit:
                AuditLog(controller: pane.audit).frame(width: Self.width, height: 600)
            }
        }
        .environment(\.values, pane.session.values)
    }

    private struct AuditLog: NSViewControllerRepresentable {
        let controller: AuditLogController

        func makeNSViewController(context: Context) -> AuditLogController { controller }
        func updateNSViewController(_ controller: AuditLogController, context: Context) {}
    }
}

/// Why a pane could not read what it shows, and reading it again.
struct ReadFailure: View {
    let words: ErrorWords
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FailureView(words: words)
            Button("Try Again", action: retry)
        }
    }
}
