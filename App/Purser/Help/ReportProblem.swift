import AppKit
import PurserKit
import SwiftUI

/// Help › Copy Logs, wherever it is chosen.
@MainActor
enum LogCopy {
    static func copy(_ session: AppSession, to pasteboard: NSPasteboard = .general) async {
        await session.readServerVersion()
        let text = await LogReport.collect(serverVersion: session.serverVersion)
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}

/// Report a Problem…: how to report one. It sends nothing; the person opens the page themselves.
struct ReportProblemView: View {
    let copyLogs: () async -> Void
    let openPage: () -> Void

    static let title = "Report a Problem"
    static let how =
        "Problems with Purser are reported on its page on GitHub, where you need an account. Say "
        + "what you did, what you expected and what happened instead."
    static let isPublic =
        "Anyone can read a report. Leave out names, amounts and the address of your server."
    static let logs =
        "The logs name the versions of Purser, your server and macOS. They hold no payees, "
        + "amounts or passwords."
    static let copied = "Copied. Paste them into your report."

    @State private var isCopying = false
    @State private var isCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(Self.how)
            Text(Self.isPublic)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Button("Copy Logs", action: copy).disabled(isCopying)
                    if isCopying {
                        ProgressView().controlSize(.small).accessibilityLabel("Copying the logs")
                    } else if isCopied {
                        Text(Self.copied).foregroundStyle(.secondary)
                            .accessibilityIdentifier("report.copied")
                    }
                }
                .frame(minHeight: 22)
                Text(Self.logs).font(.subheadline).foregroundStyle(.secondary)
            }
            HStack {
                HelpButton(topic: .troubleshooting)
                Spacer()
                Button("Open the Page on GitHub", action: openPage)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(width: 440)
    }

    private func copy() {
        isCopying = true
        Task {
            await copyLogs()
            isCopying = false
            isCopied = true
            AccessibilityNotification.Announcement(Self.copied).post()
        }
    }

    static func show(_ session: AppSession) {
        SmallWindow.show("report-problem", title: title) {
            ReportProblemView(
                copyLogs: { await LogCopy.copy(session) },
                openPage: { NSWorkspace.shared.open(PurserLinks.problems) })
        }
    }
}
