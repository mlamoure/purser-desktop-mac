import PurserKit
import SwiftUI

/// The Connect window's content: what the step needs above, its buttons at the foot, and the steps
/// of a setup at its left.
struct ConnectView: View {
    static func size(showsSteps: Bool) -> CGSize {
        showsSteps ? CGSize(width: 740, height: 560) : CGSize(width: 500, height: 420)
    }

    @Bindable var model: ConnectModel
    let screen: SetupScreen
    /// Opens the sheet that takes a one-time code.
    let useCode: () -> Void
    let openURL: (URL) -> Void
    /// Closes the window.
    let close: () -> Void

    @FocusState private var focus: Field?
    private enum Field { case link, device, tryAgain }

    var body: some View {
        let size = Self.size(showsSteps: model.showsSteps)
        HStack(spacing: 0) {
            if model.showsSteps {
                SetupRail(model: screen.model).frame(width: 200)
                Divider()
            }
            switch model.page {
            case .administrator, .steps:
                SetupView(screen: screen, chooseServer: model.chooseServer)
            default: column
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private var column: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    page
                    ForEach(model.problems, id: \.self) { problem in
                        ConnectNote(problem, isProblem: true).accessibilityIdentifier(
                            "connect.problem")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .scrollBounceBehavior(.basedOnSize)
            HStack(spacing: 8) {
                HelpButton(topic: .connect)
                if let progress = model.progress { ConnectProgress(progress) }
                buttons
            }
            .padding([.horizontal, .bottom], 20)
            .padding(.top, 8)
        }
        .task(id: model.page) { focusField() }
        .onChange(of: model.returns) {
            // The value may be the same as before, and setting that again does nothing.
            focus = nil
            Task { focusField() }
        }
        .onChange(of: model.progress) { _, progress in
            if let progress { say(progress) } else { focusField() }
        }
        .onChange(of: model.problems) { _, problems in
            if !problems.isEmpty { say(problems.joined(separator: " ")) }
        }
        .onChange(of: model.page) { _, page in
            if case .version(let problem) = page { say(problem.sentence) }
        }
        .onChange(of: model.setup?.notices ?? []) { _, notices in
            if !notices.isEmpty { say(notices.joined(separator: " ")) }
        }
    }

    // MARK: Pages

    @ViewBuilder private var page: some View {
        switch model.page {
        case .link: linkPage
        case .signIn: signInPage
        case .waiting:
            ConnectHeading(ConnectWords.signInTo(model.server))
            ConnectProgress(ConnectWords.waiting(model.server))
            if model.isUnknownToBrowser { UnknownToBrowser() }
            Text(ConnectWords.waitingHelp).fixedSize(horizontal: false, vertical: true)
            BrowserButtons(model: model, openURL: openURL)
        case .resuming:
            ConnectHeading(ConnectWords.signInTo(model.server))
            ConnectProgress(ConnectWords.signingIn(model.server))
        case .offline(let reason):
            ConnectHeading(ConnectWords.offline(model.server))
            ConnectNote(reason).accessibilityIdentifier("connect.problem")
        case .identityChanged(let pinned, let presented):
            ConnectHeading(ConnectWords.identityChanged)
            ConnectNote(ConnectWords.identityHelp(model.server))
                .accessibilityIdentifier("connect.problem")
            Fingerprint("Paired certificate authority", pinned, id: "connect.pinned")
            Fingerprint("What the server presented", presented, id: "connect.presented")
        case .version(let problem): VersionPage(problem: problem, server: model.versionServer)
        case .findingSetup(let problem):
            ConnectHeading(ConnectWords.signInTo(model.server))
            if let problem {
                ConnectNote(problem, isProblem: true).accessibilityIdentifier("connect.problem")
            } else {
                ConnectProgress(ConnectWords.signingIn(model.server))
            }
        case .administrator, .steps: EmptyView()
        case .memoryOnly:
            ConnectHeading("Signed in to \(model.server)")
            ConnectNote(ConnectWords.memoryOnly)
                .accessibilityIdentifier("connect.memoryOnly")
        }
    }

    @ViewBuilder private var linkPage: some View {
        if model.connect.server != nil {
            ConnectNote(ConnectWords.replaces(model.server)).accessibilityIdentifier(
                "connect.replaces")
        }
        Text(ConnectWords.linkHelp).fixedSize(horizontal: false, vertical: true)
        VStack(alignment: .leading, spacing: 6) {
            Text(ConnectWords.newServerHelp).fixedSize(horizontal: false, vertical: true)
            CommandLine(ConnectWords.linkCommand, id: "connect.command")
        }
        VStack(alignment: .leading, spacing: 6) {
            Text(ConnectWords.linkLabel).accessibilityHidden(true)
            TextField(
                ConnectWords.linkLabel, text: $model.link,
                prompt: Text(verbatim: "purser://connect?url=https://…")
            )
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .autocorrectionDisabled()
            .focused($focus, equals: .link)
            // The title of a field whose label is hidden does not reach VoiceOver.
            .accessibilityLabel(ConnectWords.linkLabel)
            .accessibilityIdentifier("connect.link")
            if model.link.isEmpty { ClipboardOffer { model.link = $0 } }
        }
        .disabled(model.isChecking)
        Caption(ConnectWords.localNetwork)
    }

    @ViewBuilder private var signInPage: some View {
        @Bindable var connect = model.connect
        ConnectHeading(ConnectWords.signInTo(model.server))
        // First, so that it is read without scrolling.
        if model.isUnknownToBrowser { UnknownToBrowser() }
        ForEach(model.setup?.notices ?? [], id: \.self) {
            ConnectNote($0).accessibilityIdentifier("connect.notice")
        }
        if model.setup?.server == .unanswered {
            ConnectNote(SetupWords.unanswered).accessibilityIdentifier("connect.unanswered")
            Button("Check Again") { model.setup?.ask() }
                .accessibilityIdentifier("connect.checkAgain")
        }
        if model.isStillListed {
            ConnectNote(ConnectWords.stillListed(model.server))
                .accessibilityIdentifier("connect.stillListed")
        }
        VStack(alignment: .leading, spacing: 6) {
            Text("Device name").accessibilityHidden(true)
            TextField("Device name", text: $connect.deviceName)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .focused($focus, equals: .device)
                .accessibilityLabel("Device name")
                .accessibilityIdentifier("connect.deviceName")
            Caption(ConnectWords.deviceHelp)
        }
        .disabled(model.isChecking)
        Text(
            model.isUnknownToBrowser
                ? ConnectWords.signInHelpUnknown(model.server)
                : ConnectWords.signInHelp(model.server)
        )
        .fixedSize(horizontal: false, vertical: true)
        Button("Use a One-Time Code…", action: useCode)
            .help(ConnectWords.codeHelp)
            .disabled(model.isChecking)
            .accessibilityIdentifier("connect.useCode")
    }

    private func focusField() {
        focus =
            switch model.page {
            case .link: .link
            case .signIn: .device
            // Never Re-pair, which would otherwise be the first button to have the keyboard.
            case .offline, .identityChanged, .version, .findingSetup(.some): .tryAgain
            default: nil
            }
    }

    private func say(_ sentence: String) {
        AccessibilityNotification.Announcement(sentence).post()
    }

    // MARK: Buttons

    @ViewBuilder private var buttons: some View {
        switch model.page {
        case .signIn, .offline: another
        case .version: if !model.canGoBack { another }
        default: EmptyView()
        }
        Spacer(minLength: 0)
        if model.canGoBack || isOverConnection {
            Button("Cancel", role: .cancel) {
                if model.canGoBack { model.goBack() } else { close() }
            }
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("connect.cancel")
        }
        Group {
            switch model.page {
            case .link:
                Button("Continue", action: model.submitLink)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("connect.continue")
            case .signIn:
                Button("Sign In with Your Browser", action: model.signIn)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("connect.signIn")
            case .offline: tryAgain
            case .identityChanged:
                Button("Re-pair", action: model.rePair)
                    .accessibilityIdentifier("connect.rePair")
                tryAgain
            case .version(let problem):
                if problem.updatesApp { DownloadsButton() }
                tryAgain
            case .findingSetup(let problem): if problem != nil { tryAgain }
            case .memoryOnly:
                Button("OK") { if !model.goesOnToSetup() { close() } }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("connect.ok")
            case .waiting, .resuming, .administrator, .steps: EmptyView()
            }
        }
        .disabled(model.isChecking)
    }

    /// The window was opened from the menu, over a working connection.
    private var isOverConnection: Bool {
        model.page == .link && model.connect.step == .signedIn
    }

    @ViewBuilder private var another: some View {
        if !model.isChecking {
            Button("Connect to Another Server…", action: model.chooseServer)
                .accessibilityIdentifier("connect.another")
        }
    }

    private var tryAgain: some View {
        Button("Try Again", action: model.tryAgain)
            .keyboardShortcut(.defaultAction)
            .focused($focus, equals: .tryAgain)
            .accessibilityIdentifier("connect.tryAgain")
    }
}

// MARK: - Parts

struct ConnectHeading: View {
    let words: String
    init(_ words: String) { self.words = words }

    var body: some View {
        Text(words)
            .font(.headline)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("connect.heading")
    }
}

/// A sentence that has to be read. What is wrong is marked, and not by its colour alone.
struct ConnectNote: View {
    let sentence: String
    var isProblem: Bool

    init(_ sentence: String, isProblem: Bool = false) {
        self.sentence = sentence
        self.isProblem = isProblem
    }

    var body: some View {
        Label {
            Text(sentence).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: isProblem ? "exclamationmark.circle.fill" : "info.circle")
                .foregroundStyle(
                    isProblem ? AnyShapeStyle(.readableRed) : AnyShapeStyle(.secondary))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(sentence)
        .accessibilityAddTraits(.isStaticText)
    }
}

/// What to do when the browser warns, and how to give Purser an address that it knows.
private struct UnknownToBrowser: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ConnectNote(ConnectWords.unknownToBrowser)
                .accessibilityIdentifier("connect.unknownToBrowser")
            Link(ConnectWords.trustedAddress, destination: ConnectWords.trustedAddressPage)
                .accessibilityIdentifier("connect.trustedAddress")
        }
    }
}

private struct Caption: View {
    let words: String
    init(_ words: String) { self.words = words }

    var body: some View {
        Text(words)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct ConnectProgress: View {
    let words: String
    init(_ words: String) { self.words = words }

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small).accessibilityHidden(true)
            Text(words).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("connect.progress")
    }
}

private struct Fingerprint: View {
    let label: String
    let groups: String?
    let id: String

    init(_ label: String, _ groups: String?, id: String) {
        self.label = label
        self.groups = groups
        self.id = id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).foregroundStyle(.secondary).accessibilityHidden(groups != nil)
            if let groups {
                FingerprintView(label: label, groups: groups, id: id)
            } else {
                Text("None").accessibilityIdentifier(id)
            }
        }
    }
}

private struct BrowserButtons: View {
    let model: ConnectModel
    let openURL: (URL) -> Void
    @State private var isCopied = false

    var body: some View {
        if case .waiting(let url) = model.page {
            HStack {
                Button("Open Browser Again") { openURL(url) }
                    .accessibilityIdentifier("connect.openBrowser")
                Button("Copy Sign-In Link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                    isCopied = true
                    AccessibilityNotification.Announcement(ConnectWords.copied).post()
                }
                .accessibilityIdentifier("connect.copySignInLink")
            }
            // Its place is kept, so nothing moves.
            Caption(ConnectWords.copied).opacity(isCopied ? 1 : 0).accessibilityHidden(!isCopied)
        }
    }
}

/// Offers the clipboard's link when the window opens. macOS only says that there is one: the app
/// reads it when the person pastes it, so the system has nothing to ask.
private struct ClipboardOffer: View {
    let take: (String) -> Void
    @State private var isOffered = false

    var body: some View {
        HStack {
            if isOffered {
                Caption(ConnectWords.clipboard)
                PasteButton(payloadType: String.self) { texts in
                    if let text = texts.first { take(text) }
                }
                .controlSize(.small)
                .accessibilityIdentifier("connect.paste")
            }
        }
        .task { await look() }
        .onReceive(
            NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)
        ) { _ in Task { await look() } }
    }

    private func look() async {
        let found = try? await NSPasteboard.general.detectedPatterns(for: [\.links])
        isOffered = found?.isEmpty == false
    }
}
