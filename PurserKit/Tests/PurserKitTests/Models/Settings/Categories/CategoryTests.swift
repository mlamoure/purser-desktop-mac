import Foundation
import Testing

@testable import PurserKit

@Suite struct CategoryTests {
    private let categories = try! json(
        """
        [{"id": "1", "path": "expenses", "name": "Expenses", "type": "category_expense"},
         {"id": "2", "path": "expenses.food", "name": "Food", "type": "category_expense"},
         {"id": "3", "path": "expenses.food.groceries", "name": "Groceries",
          "description": "Food to cook"},
         {"id": "4", "path": "expenses.food.dining", "name": "Dining"},
         {"id": "5", "path": "income", "name": "Income", "type": "category_income"},
         {"id": "6", "path": "income.salary", "name": "Salary"}]
        """
    ).elements

    @Test func parentsComeBeforeTheirChildrenByName() {
        let lines = CategoryNode.tree(categories).flatMap(\.lines)
        #expect(
            lines.map(\.name) == ["Expenses", "Food", "Dining", "Groceries", "Income", "Salary"])
        #expect(lines.map(\.depth) == [0, 1, 2, 2, 0, 1])
        #expect(lines[1].children.count == 2)
        #expect(lines.map(\.canHoldMore) == [true, true, false, false, true, true])
    }

    @Test func aNewCategoryGoesUnderItsParent() throws {
        let food = CategoryNode.tree(categories)[0].children[0]
        var new = NewCategory(under: food)
        #expect(!new.isReady)
        new.name = " Snacks "
        #expect(new.isReady)
        #expect(
            new.request
                == .json(
                    "POST", "/categories",
                    [
                        "name": "Snacks", "description": .null, "type": "category_expense",
                        "parent_id": "2", "currency": "USD",
                    ]))
    }

    @Test func anEditSendsTheNameAndTheDescription() throws {
        let groceries = CategoryNode.tree(categories)[0].children[0].children[1]
        #expect(CategoryEdit(groceries, name: "Groceries", about: "Food to cook") == nil)
        let edit = try #require(CategoryEdit(groceries, name: "Market", about: "Food to cook"))
        #expect(edit.problem == nil)
        #expect(
            edit.request
                == .json(
                    "PATCH", "/categories/3", ["name": "Market", "description": "Food to cook"]))
        #expect(CategoryEdit(groceries, name: " ", about: "")?.problem == "Enter a name.")
    }
}
