import Foundation
import PurserAPI

/// What the New Account sheet holds, and how it is saved.
public struct NewAccount: Hashable, Sendable {
    public enum Form: Hashable, Sendable, CaseIterable {
        /// An account with transactions.
        case account
        /// Something owned that is valued by hand: a house, a car.
        case asset
    }

    public var form = Form.account
    public var name = ""
    /// The path as typed. Empty for the usual one.
    public var path = ""

    public var type = "checking"
    public var currency = "USD"

    public var assetKind = "house"
    public var purchasedOn: LedgerDay?
    public var price: Money?
    public var description = ""

    public init() {}

    /// The types an account can start with. An asset has its own form.
    public static let types = ["checking", "savings", "cash", "credit_card", "brokerage", "loan"]

    /// The server takes no longer description.
    public static let longestDescription = 500

    /// Why it cannot be saved yet, by the field's name. Nil when it can.
    public func problem(_ values: Values) -> (field: String, message: String)? {
        if name.trimmed.isEmpty { return ("name", "Enter a name.") }
        switch form {
        case .account:
            let code = currency.trimmed
            if code.count != 3 || !code.allSatisfy({ $0.isASCII && $0.isLetter }) {
                return ("currency", "Enter a currency's three letters, such as USD.")
            }
        case .asset:
            if let price, price.decimal < 0 {
                return ("price", "Enter a price such as \(values.example("450000.00")).")
            }
            if description.trimmed.unicodeScalars.count > Self.longestDescription {
                return ("description", "Use at most \(Self.longestDescription) characters.")
            }
        }
        return nil
    }

    /// The path it gets when none is typed. The server would put an account without one outside
    /// both assets and liabilities.
    public var usualPath: String {
        let isOwed = form == .account && ["credit_card", "loan"].contains(type)
        return "\(isOwed ? "liabilities" : "assets").\(pathLabel)"
    }

    /// The name as a path has it: "Main Street House" is `main_street_house`.
    private var pathLabel: String {
        var label = ""
        for character in name.lowercased() {
            if character.isASCII, character.isLetter || character.isNumber {
                label.append(character)
            } else if !label.isEmpty, label.last != "_" {
                label.append("_")
            }
        }
        // As the web: the ends are cleaned first, then it is cut.
        while label.last == "_" { label.removeLast() }
        if label.isEmpty { return form == .asset ? "asset" : "account" }
        return String(label.prefix(60))
    }

    // MARK: Saving

    /// The account that was made. `priceProblem` says why its purchase price was not recorded.
    public struct Created: Sendable {
        public let id: String
        public let priceProblem: ErrorWords?
    }

    /// Creates it. An asset's price is a second request; when that fails the asset is there all the
    /// same, so it is no reason to throw.
    public func create(_ client: PurserClient, today: LedgerDay) async throws -> Created {
        let request = self.request
        let account = try await client.call {
            try await $0.createAccount(body: .json(request)).created.body.json
        }
        guard form == .asset, let price, price.decimal != 0 else {
            return Created(id: account.id, priceProblem: nil)
        }
        do {
            _ = try await client.write(
                .json(
                    "POST", "/accounts/\(account.id)/value-changes",
                    [
                        "as_of": .string((purchasedOn ?? today).iso),
                        "amount": .string(price.string), "kind": "capital",
                        "note": "Purchase price",
                    ]))
            return Created(id: account.id, priceProblem: nil)
        } catch {
            return Created(id: account.id, priceProblem: ErrorWords(error))
        }
    }

    private var request: Components.Schemas.AccountCreate {
        let path = path.trimmed.isEmpty ? usualPath : path.trimmed
        switch form {
        case .account:
            return .init(
                currency: currency.trimmed.uppercased(), name: name.trimmed,
                path: path, _type: type)
        case .asset:
            let description = description.trimmed
            return .init(
                acquiredOn: purchasedOn?.iso,
                assetDescription: description.isEmpty ? nil : description,
                assetKind: .init(rawValue: assetKind), currency: "USD", name: name.trimmed,
                path: path, _type: "property")
        }
    }
}

extension NewAccount.Created {
    /// What the person has to know when the price was not recorded.
    public var alert: String? {
        priceProblem.map { problem in
            let reason = problem.sentence.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            return "The asset was created, but its purchase price was not recorded: \(reason). "
                + "Record it from the asset's page."
        }
    }
}

extension String {
    fileprivate var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
