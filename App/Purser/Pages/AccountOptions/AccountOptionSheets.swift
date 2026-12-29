import AppKit
import PurserKit
import SwiftUI

/// Opens what an option asks, on a window. The account is read first: a sheet starts with what is
/// there now, not with what a list said a while ago.
@MainActor struct AccountOptionSheets {
    let session: AppSession
    let writer: AccountWriter

    private var values: Values { session.values }

    func open(
        _ option: AccountOption, in window: NSWindow, row: String? = nil,
        entries: [(transaction: String, line: Int)] = []
    ) async {
        do {
            switch option {
            case .hide, .unhide: return try await setHidden(option == .hide, in: window)
            case .addFavorite, .removeFavorite:
                return try await UndoableWrite.irreversibly(in: window) {
                    try await writer.setFavorite(option == .addFavorite)
                }
            case .reopen: return try await reopen(in: window)
            default: break
            }
            let account = try await writer.settings()
            let sheet = try await sheet(option, account, in: window, row: row, entries: entries)
            // Something else was opened while the account was being read.
            guard window.attachedSheet == nil else { return }
            sheet.environment(\.values, values).present(in: window)
        } catch is CancellationError {
        } catch { Alerts.show(error, title: Self.failure(option), in: window) }
    }

    private static func failure(_ option: AccountOption) -> String {
        switch option {
        case .hide: "The account was not hidden."
        case .unhide: "The account was not unhidden."
        case .addFavorite: "The account was not added to favorites."
        case .removeFavorite: "The account was not removed from favorites."
        case .reopen: "The account was not reopened."
        default: "The account could not be read."
        }
    }

    // MARK: At once

    private func setHidden(_ isHidden: Bool, in window: NSWindow) async throws {
        try await UndoableWrite.irreversibly(in: window) { try await writer.setHidden(isHidden) }
    }

    private func reopen(in window: NSWindow) async throws {
        let isSure = await Alerts.confirm(
            "Reopen this account?", detail: "It will accept writes again.",
            action: "Reopen Account", undoable: true, in: window)
        guard isSure else { return }
        try await UndoableWrite.irreversibly(in: window) { try await writer.reopen() }
    }

    // MARK: Sheets

    private func sheet(
        _ option: AccountOption, _ account: AccountSettings, in window: NSWindow, row: String?,
        entries: [(transaction: String, line: Int)]
    ) async throws -> AnyView {
        let say = { (words: String) in
            AccountFacts.of(session).say(words, of: account.id)
            AccessibilityNotification.Announcement(words).post()
        }
        if option == .mergeSplitEntries {
            let model = MergeModel(
                account, writer: writer, values: values, row: row, entries: entries)
            return AnyView(MergeSheet(model: model, window: window))
        }
        guard let today = session.today else { throw CancellationError() }
        switch option {
        case .reconcile where account.isBrokerage:
            return AnyView(
                CashReconcileSheet(
                    account: account, today: today, writer: writer,
                    names: PathNames(try await writer.categories()), window: window, say: say))
        case .reconcile:
            let model = ReconcileModel(account, writer: writer, today: today)
            return AnyView(ReconcileSheet(model: model, today: today, window: window, say: say))
        case .startingBalance:
            return AnyView(
                StartingBalanceSheet(
                    model: StartingBalance(account, writer: writer), name: account.name,
                    window: window, say: say))
        case .close:
            let closing = ClosingAccount(account, categories: try await writer.categories())
            return AnyView(CloseAccountSheet(closing: closing, writer: writer, window: window))
        default:
            // The day is a help only: the sheet opens without it.
            let day = option == .statementDay ? try? await writer.closingDay() : nil
            let assets = option == .securedBy ? try await writer.assets(for: account) : []
            return AnyView(
                AccountSettingSheet(
                    option: option, draft: AccountDraft(account), today: today,
                    isAdministrator: session.person?.isAdministrator == true, suggestion: day,
                    assets: assets, writer: writer, window: window))
        }
    }
}

/// Quiet words under a field.
struct HelpText: View {
    private let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A label and its control side by side, for a sheet that is wider than a form.
struct BesideStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            configuration.label
            configuration.content
        }
    }
}
