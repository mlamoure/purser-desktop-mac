import AppKit
import PurserKit
import SwiftUI

/// Settings › Agents & API: tokens, what agents and webhooks are told, when an agent asks first,
/// and how the agent shows in Purser. A member has the first and the last.
@MainActor @Observable final class AgentsAPIPane: RowLanding {
    enum Segment: String, CaseIterable {
        case tokens = "Tokens"
        case events = "Events"
        case askBefore = "Ask Me Before"
        case integration = "Agent Purser UI Integration"

        var isForAdministrators: Bool { self == .events || self == .askBefore }
    }

    var segment = Segment.tokens

    @ObservationIgnored let session: AppSession
    @ObservationIgnored let settings: ServerSettingsModel
    @ObservationIgnored let tokens: TokensPane
    @ObservationIgnored let events: EventsPane
    @ObservationIgnored let integration: AgentIntegrationModel
    @ObservationIgnored let place = PanePlace()

    init(session: AppSession) {
        self.session = session
        settings = ServerSettingsModel(session: session)
        tokens = TokensPane(session: session, settings: settings, place: place)
        events = EventsPane(session: session, place: place)
        integration = AgentIntegrationModel(session: session)
    }

    static func make(_ session: AppSession) -> NSViewController {
        let pane = AgentsAPIPane(session: session)
        return SettingsPaneController(
            place: pane.place, landing: pane, follow: pane.follow,
            content: AgentsAPIPaneView(pane: pane))
    }

    var isAdministrator: Bool { session.person?.isAdministrator == true }

    var segments: [Segment] {
        Segment.allCases.filter { isAdministrator || !$0.isForAdministrators }
    }

    func land(on row: String) {
        let place: Segment =
            switch row {
            case "events": .events
            case "ask-before": .askBefore
            case "integration": .integration
            default: .tokens
            }
        if segments.contains(place) { segment = place }
    }

    func follow(_ shows: Bool) {
        shows ? tokens.model.start() : tokens.model.stop()
        shows ? integration.start() : integration.stop()
        shows && isAdministrator ? settings.start() : settings.stop()
        shows && isAdministrator ? events.model.start() : events.model.stop()
    }

    /// The agent pane of a main window has the steps.
    func showConnectSteps() {
        func front() -> MainWindowController? {
            NSApp.orderedWindows.lazy
                .compactMap { $0.windowController as? MainWindowController }.first
        }
        if front() == nil { CommandCenter.shared.app?.perform(.newWindow) }
        guard let main = front() else { return }
        main.window?.makeKeyAndOrderFront(nil)
        main.perform(.connectAgent)
    }
}

struct AgentsAPIPaneView: View {
    @Bindable var pane: AgentsAPIPane

    var body: some View {
        VStack(spacing: 0) {
            Picker("Agents & API", selection: $pane.segment) {
                ForEach(pane.segments, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier("agents.segments")
            .padding(.top, 16)
            PaneScroll {
                switch pane.segment {
                case .tokens: TokensView(pane: pane.tokens)
                case .events: EventsView(pane: pane.events, settings: pane.settings)
                case .askBefore: AskBeforeView(session: pane.session, settings: pane.settings)
                case .integration: IntegrationView(pane: pane)
                }
            }
            // Each section starts at its top.
            .id(pane.segment)
        }
    }
}
