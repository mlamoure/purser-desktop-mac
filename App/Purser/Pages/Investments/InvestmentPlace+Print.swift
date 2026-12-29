import PurserKit

/// What the reports of the views of investments have in common.
extension InvestmentPlace {
    /// The account whose page this is, or Investments.
    var reportTitle: String {
        accountName ?? Route.investments.title
    }

    /// The name of the print job and of the file: `Example Brokerage Performance`.
    func reportName(_ view: String) -> String {
        [accountName, view].compactMap(\.self).joined(separator: " ")
    }

    /// `Performance · Retirement accounts · Sep 27, 2026 – Dec 26, 2026`
    func reportWords(_ view: String, groups: [String], _ days: String?) -> String {
        // A remembered group that no account is in any more reads as every account.
        let group = account == nil ? choices.group.flatMap { groups.contains($0) ? $0 : nil } : nil
        let accounts = group.map {
            "\(context.session.values.choice(.investmentGroup, $0)) accounts"
        }
        return [view, accounts, days].compactMap(\.self).joined(separator: " · ")
    }

    private var accountName: String? {
        account.map { context.session.title(of: .account($0, transaction: nil)) }
    }
}
