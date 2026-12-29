import AppKit
import PurserKit
import SwiftUI

/// The Loan and Property menus on one account. Part of the Account menu's options, which ask here
/// for these commands.
@MainActor struct LoanPropertyCommands {
    let session: AppSession
    let window: NSWindow?
    /// Nil without an account in view.
    let account: String?

    static let loan: [CommandID] = [.recordBalance, .changeBalance, .loanTerms]
    static let property: [CommandID] = [
        .recordValue, .changeValue, .editPropertyDetails, .disposeProperty,
    ]

    static func has(_ command: CommandID) -> Bool {
        loan.contains(command) || property.contains(command)
    }

    func canPerform(_ command: CommandID) -> Bool {
        // The household's day comes with the first reads, and the Mac's may be another.
        guard let account, window != nil, session.today != nil else { return false }
        let facts = AccountFacts.of(session)
        // Whoever may rename an account may change it, and a closed one takes no change.
        guard facts.offers(.rename, on: account) else { return false }
        return switch facts.account(account)?.type {
        case "loan": Self.loan.contains(command)
        case "property": Self.property.contains(command)
        default: false
        }
    }

    func perform(_ command: CommandID) {
        guard canPerform(command), let window, let account,
            let writer = LoanPropertyWriter(account: account, session: session)
        else { return }
        AccountFacts.of(session).say(nil, of: account)
        Task {
            await LoanPropertySheets(session: session, writer: writer).open(command, in: window)
        }
    }
}

/// Opens a sheet of a loan or a property. What it changes is read first: it starts with what is
/// there now.
@MainActor private struct LoanPropertySheets {
    let session: AppSession
    let writer: LoanPropertyWriter

    func open(_ command: CommandID, in window: NSWindow) async {
        do {
            let sheet = try await sheet(command, in: window)
            // Something else was opened while the account was being read.
            guard window.attachedSheet == nil else { return }
            sheet.environment(\.values, session.values).present(in: window)
        } catch is CancellationError {
        } catch { Alerts.show(error, title: "The account could not be read.", in: window) }
    }

    private func sheet(_ command: CommandID, in window: NSWindow) async throws -> AnyView {
        guard let today = session.today else { throw CancellationError() }
        let id = writer.account
        let say = { (words: String) in
            AccountFacts.of(session).say(words, of: id)
            AccessibilityNotification.Announcement(words).post()
        }
        switch command {
        case .loanTerms:
            async let terms = writer.terms()
            async let categories = writer.interestCategories()
            let account = try await writer.settings()
            return AnyView(
                LoanTermsSheet(
                    terms: try await terms, name: account.name, currency: account.currency,
                    categories: try await categories, today: today, values: session.values,
                    writer: writer, window: window))
        case .editPropertyDetails, .disposeProperty:
            let property = try await writer.property()
            guard command == .disposeProperty else {
                return AnyView(
                    PropertyDetailsSheet(
                        property: property, today: today, writer: writer, window: window,
                        say: say))
            }
            return AnyView(
                DisposalSheet(
                    property: property, today: today,
                    model: DisposalModel(today: today, writer: writer), window: window, say: say))
        default:
            let account = try await writer.settings()
            guard command == .recordValue || command == .recordBalance else {
                return AnyView(
                    ValueChangeSheet(
                        account: account, today: today, writer: writer, window: window, say: say))
            }
            return AnyView(
                ValueRecordSheet(
                    account: account, today: today, writer: writer, window: window, say: say))
        }
    }
}
