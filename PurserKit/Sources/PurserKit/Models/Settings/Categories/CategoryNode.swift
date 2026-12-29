import Foundation

/// A category with those under it, as the Categories pane lists them.
public struct CategoryNode: Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let path: String
    /// What belongs in it, for the AI. Empty when it has none.
    public let about: String
    /// `category_expense` or `category_income`.
    let type: String
    public let children: [CategoryNode]

    /// Expenses and Income themselves, which hold everything else.
    public var isRoot: Bool { !path.contains(".") }

    /// How far down it is: 0 for a root.
    public var depth: Int { path.count { $0 == "." } }

    /// The server keeps a root, a group and a category in it, as the web's page offers.
    public var canHoldMore: Bool { depth < 2 }

    /// Every category under its parent, each level by name.
    static func tree(_ categories: [JSONValue]) -> [CategoryNode] {
        let under = Dictionary(grouping: categories) { category in
            let parts = (category.text("path") ?? "").split(separator: ".")
            return parts.dropLast().joined(separator: ".")
        }
        func nodes(in parent: String) -> [CategoryNode] {
            (under[parent] ?? []).map { category in
                let path = category.text("path") ?? ""
                return CategoryNode(
                    id: category.text("id") ?? path, name: category.text("name") ?? path,
                    path: path, about: category.text("description") ?? "",
                    type: category.text("type") ?? "", children: path.isEmpty ? [] : nodes(in: path)
                )
            }.sorted { ($0.name.lowercased(), $0.path) < ($1.name.lowercased(), $1.path) }
        }
        // The roots by path: Expenses, then Income.
        return nodes(in: "").sorted { $0.path < $1.path }
    }

    /// Itself and everything under it, as the outline lists them.
    public var lines: [CategoryNode] { [self] + children.flatMap(\.lines) }
}

/// A category that is being added.
public struct NewCategory: Hashable, Sendable {
    public let parent: CategoryNode
    public var name = ""
    public var about = ""

    public init(under parent: CategoryNode) { self.parent = parent }

    public var isReady: Bool { !name.cleaned.isEmpty }

    var request: APIRequest {
        let about = about.cleaned
        return .json(
            "POST", "/categories",
            [
                "name": .string(name.cleaned), "type": .string(parent.type),
                "description": about.isEmpty ? .null : .string(about),
                "parent_id": .string(parent.id), "currency": "USD",
            ])
    }
}

/// A category's name and description after an edit.
public struct CategoryEdit: Hashable, Sendable {
    public let id: String
    let path: String
    let after: Text

    struct Text: Hashable, Sendable {
        let name: String
        let about: String

        var body: JSONValue { ["name": .string(name), "description": .string(about)] }
    }

    /// Nil when nothing changed.
    public init?(_ category: CategoryNode, name: String, about: String) {
        id = category.id
        path = "/categories/\(category.id)"
        after = Text(name: name.cleaned, about: about.cleaned)
        if after == Text(name: category.name, about: category.about) { return nil }
    }

    /// Why it cannot be saved.
    public var problem: String? { after.name.isEmpty ? "Enter a name." : nil }

    var request: APIRequest { .json("PATCH", path, after.body) }
}

/// The words beside the categories.
public enum CategoryWords {
    public static let help =
        "Categories are a curated, finite set. Descriptions are written for the AI classifier: say "
        + "what belongs and what does not. Deleting is only possible while a category is unused; "
        + "rename instead once it carries history."
    public static let review = "Flag bank-sync transactions with no category for review"
    public static let reviewHelp =
        "The flag clears as soon as a rule, Purser's memory of the payee, the AI categorizer, you "
        + "or your agent gives the transaction a category. Reconciliation adjustments are flagged "
        + "whatever this says."
}
