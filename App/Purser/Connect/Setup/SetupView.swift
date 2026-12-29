import PurserKit
import SwiftUI

/// The steps of a setup at the left of the Connect window.
struct SetupRail: View {
    let model: SetupModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(SetupModel.Step.allCases) { step in
                StepRow(title: step.name, place: place(of: step))
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 20)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Setup steps")
    }

    private func place(of step: SetupModel.Step) -> StepRow.Place {
        // Until the person is signed in they are at the first one.
        let current = model.step ?? .admin
        if step == current { return .current }
        if step.rawValue > current.rawValue { return .ahead }
        return model.hasSkipped(step) ? .skipped : .done
    }
}

/// The step the setup is at, with its buttons at the foot.
struct SetupView: View {
    @Bindable var screen: SetupScreen
    /// Another server than this one.
    let chooseServer: () -> Void

    @FocusState private var focus: Field?
    private enum Field { case code, email, token }

    private var model: SetupModel { screen.model }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    step
                    // The bank feed's stands with its field.
                    if model.step != .feed { refusal }
                }
                .disabled(screen.isWorking)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .scrollBounceBehavior(.basedOnSize)
            HStack(spacing: 8) {
                HelpButton(topic: .connect)
                if let words = progress { ConnectProgress(words) }
                foot
            }
            .padding([.horizontal, .bottom], 20)
            .padding(.top, 8)
        }
        .environment(\.settingHelpWidth, 480)
        .task(id: Turn(step: model.step, refusals: screen.refusals)) { await focusField() }
        .onChange(of: model.step) { _, step in
            guard let step else { return }
            let count = SetupModel.Step.allCases.count
            AccessibilityNotification.Announcement(
                "Step \(step.number) of \(count), \(step.title)"
            ).post()
        }
    }

    /// Each of these puts the keyboard into the step's first empty field.
    private struct Turn: Equatable {
        let step: SetupModel.Step?
        let refusals: Int
    }

    private func focusField() async {
        let wanted: Field? =
            switch model.step {
            case nil: screen.administrator.setupCode.isEmpty ? .code : .email
            case .feed: model.feed == .none ? .token : nil
            default: nil
            }
        await $focus.take(wanted)
    }

    @ViewBuilder private var refusal: some View {
        if let failure = screen.failure {
            ConnectNote(failure.sentence, isProblem: true)
                .accessibilityIdentifier("setup.problem")
        }
    }

    private var progress: String? {
        guard screen.isWorking else { return nil }
        return switch model.step {
        case .feed: "Connecting…"
        case nil: "Creating the admin account…"
        default: "Saving…"
        }
    }

    // MARK: Steps

    @ViewBuilder private var step: some View {
        switch model.step {
        case nil: administrator
        case .key: key
        case .feed: feed
        case .map: map
        case .history: history
        case .agent: agent
        case .admin: EmptyView()
        }
    }

    @ViewBuilder private var administrator: some View {
        ConnectHeading(SetupWords.welcome)
        paragraph(SetupWords.intro)
        Text(SetupModel.Step.admin.title).fontWeight(.semibold)
            .accessibilityAddTraits(.isHeader)
        Form {
            field("Setup code") {
                TextField("", text: $screen.administrator.setupCode)
                    .font(.system(.body, design: .monospaced))
                    .focused($focus, equals: .code)
                    .accessibilityIdentifier("setup.code")
            }
            field("Email") {
                TextField("", text: $screen.administrator.email)
                    .focused($focus, equals: .email)
                    .accessibilityIdentifier("setup.email")
            }
            field("Password (8+ characters)") {
                SecureField("", text: $screen.administrator.password)
                    .accessibilityIdentifier("setup.password")
            }
        }
        .formStyle(.columns)
        Text(screen.administrator.hint ?? " ")
            .font(.subheadline)
            .accessibilityHidden(screen.administrator.hint == nil)
            .accessibilityIdentifier("setup.hint")
        SettingHelp(SetupWords.codeHelp)
        CommandLine(SetupWords.codeCommand, id: "setup.command")
        SettingHelp(SetupWords.codeShape)
        CommandLine(SetupWords.codeCommandHelm, id: "setup.commandHelm")
    }

    @ViewBuilder private var key: some View {
        heading(.key)
        paragraph(SetupWords.keyHelp)
        if let key = screen.key {
            EncryptionKeyFields(shown: key, isStored: $screen.isKeyStored)
        } else if screen.failure == nil {
            ConnectProgress("Reading the key…")
        }
    }

    @ViewBuilder private var feed: some View {
        heading(.feed)
        section(FeedProvider.simplefin.name, FeedProvider.simplefin.about) {
            switch model.feed {
            case .fetched: paragraph(SetupWords.feedConnected)
            case .unfetched:
                paragraph(SetupWords.feedUnfetched)
                Button("Fetch Accounts", action: screen.fetchFeed)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("setup.fetch")
            case .none:
                paragraph(SetupWords.tokenHelp)
                Link("Open SimpleFIN Bridge", destination: SetupWords.bridge)
                    .accessibilityIdentifier("setup.bridge")
                HStack(alignment: .firstTextBaseline) {
                    Text("Setup token").accessibilityHidden(true)
                    TextField(
                        "Setup token", text: $screen.token, prompt: Text(verbatim: "aHR0cHM6Ly9…")
                    )
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .token)
                    .accessibilityLabel("Setup token")
                    .accessibilityIdentifier("setup.token")
                    Button("Connect & Fetch", action: screen.connectFeed)
                        .keyboardShortcut(.defaultAction)
                        .disabled(isBlank(screen.token))
                        .accessibilityIdentifier("setup.connect")
                }
            }
            refusal
        }
        if let config = model.accounts?.config {
            Divider()
            section(
                FeedProvider.plaid.name,
                config.hasPlaid
                    ? FeedProvider.plaid.about
                    : "\(SetupWords.comingSoon). \(FeedProvider.plaid.soon)"
            ) {
                if config.hasPlaid { paragraph(SetupWords.plaid) }
            }
        }
    }

    @ViewBuilder private var map: some View {
        heading(.map)
        paragraph(SetupWords.mapHelp)
        PaneTableView(
            table: screen.accounts.list,
            rows: SetupAccountsTable.rows(model.accounts, hasToday: screen.session.today != nil),
            problem: model.accounts?.failure, height: 270)
        ForEach(model.accounts?.connections.compactMap(\.unread) ?? [], id: \.self) {
            ConnectNote($0, isProblem: true)
        }
    }

    @ViewBuilder private var history: some View {
        heading(.history)
        paragraph(SetupWords.historyHelp)
        Button("Import…", action: screen.importHistory)
            .accessibilityIdentifier("setup.import")
    }

    @ViewBuilder private var agent: some View {
        heading(.agent)
        paragraph(SetupWords.agentHelp)
        if hasToken { ConnectNote(SetupWords.agentConnected) }
        if hasToken {
            Button("Create Agent Token…", action: screen.createToken)
                .accessibilityIdentifier("setup.createToken")
        } else {
            Button("Create Agent Token…", action: screen.createToken)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("setup.createToken")
        }
        SettingHelp(SetupWords.agentLater)
        if let problem = screen.tokens.model.problem { FailureView(words: problem) }
    }

    private var hasToken: Bool { screen.tokens.model.tokens?.isEmpty == false }

    // MARK: Buttons

    @ViewBuilder private var foot: some View {
        if model.step == nil, !screen.isWorking {
            Button("Connect to Another Server…", action: chooseServer)
                .accessibilityIdentifier("connect.another")
        }
        Spacer(minLength: 0)
        Group {
            if model.canGoBack {
                Button("Go Back", action: model.goBack).accessibilityIdentifier("setup.goBack")
            }
            switch model.step {
            case nil:
                Button("Create Admin", action: screen.createAdministrator)
                    .keyboardShortcut(.defaultAction)
                    .disabled(screen.administrator.hint != nil)
                    .accessibilityIdentifier("setup.createAdmin")
            case .key: keyButtons
            case .feed: next(isDone: model.feed == .fetched)
            case .map: next(isDone: true)
            case .history: next(isDone: model.hasImported)
            case .agent: next(isDone: hasToken, done: "Finish")
            case .admin: EmptyView()
            }
        }
        .disabled(screen.isWorking)
    }

    /// Return alone must not end the only showing of the key.
    @ViewBuilder private var keyButtons: some View {
        if screen.key == nil, screen.failure != nil {
            Button("Try Again", action: screen.readKey)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("setup.tryAgain")
        }
        Button("Continue", action: screen.confirmKey)
            .keyboardShortcut(.return, modifiers: .command)
            .help("Press ⌘Return to continue")
            .disabled(!screen.isKeyStored || screen.key == nil)
            .accessibilityIdentifier("setup.continue")
    }

    @ViewBuilder private func next(isDone: Bool, done: String = "Continue") -> some View {
        if isDone {
            Button(done, action: model.goOn)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("setup.continue")
        } else {
            Button("Skip for Now", action: model.goOn).accessibilityIdentifier("setup.skip")
        }
    }

    // MARK: Parts

    private func heading(_ step: SetupModel.Step) -> some View { ConnectHeading(step.title) }

    private func paragraph(_ words: String) -> some View {
        Text(words).fixedSize(horizontal: false, vertical: true)
    }

    private func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func field(_ label: String, @ViewBuilder _ content: () -> some View) -> some View {
        LabeledContent {
            content()
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .frame(width: 280)
                .accessibilityLabel(label)
        } label: {
            Text(label).fixedSize()
        }
    }

    private func section(
        _ name: String, _ about: String, @ViewBuilder _ content: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(name).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
            SettingHelp(about)
            content()
        }
    }
}

extension FocusState.Binding {
    /// Puts the keyboard into a field that may not take it yet: it comes with the step, or is dimmed
    /// until the refusal is there.
    @MainActor func take(_ wanted: Value) async {
        for _ in 0..<20 {
            wrappedValue = wanted
            try? await Task.sleep(for: .milliseconds(50))
            if wrappedValue == wanted || Task.isCancelled { return }
        }
    }
}
