import XCTest

/// Every page in the smallest window: no control and no words reach past an edge.
final class MinimumSizeTests: WindowsUITestCase {
    private static let controls: Set<XCUIElement.ElementType> = [
        .button, .popUpButton, .menuButton, .radioButton, .checkBox, .textField, .searchField,
        .staticText, .segmentedControl, .comboBox, .datePicker, .image, .link,
    ]

    private func check(_ page: String, file: StaticString = #filePath, line: UInt = #line) throws {
        _ = try settled()
        attach(page)
        let whole = try app.windows.firstMatch.snapshot()
        XCTAssertEqual(whole.frame.size, CGSize(width: 900, height: 560), page)
        let edge = whole.frame.insetBy(dx: -1, dy: -1)
        var cut: [String] = []
        // What scrolls may go on below; a list may also go on to the side.
        func look(_ element: any XCUIElementSnapshot, scrolls: Bool) {
            switch element.elementType {
            case .outline, .table, .scrollBar, .popover, .menu: return
            default: break
            }
            let frame = element.frame
            if Self.controls.contains(element.elementType), !frame.isEmpty {
                let fits =
                    frame.minX >= edge.minX && frame.maxX <= edge.maxX
                    && (scrolls || (frame.minY >= edge.minY && frame.maxY <= edge.maxY))
                if !fits {
                    let words = element.label.isEmpty ? element.title : element.label
                    cut.append("\(element.elementType.rawValue) \(words) \(frame)")
                }
            }
            let isScroll = element.elementType == .scrollView
            for child in element.children { look(child, scrolls: scrolls || isScroll) }
        }
        look(whole, scrolls: false)
        XCTAssertEqual(cut, [], page, file: file, line: line)
    }

    private func smallest(_ page: String, scene: String? = nil) throws {
        open(page, scene: scene)
        resize(app.windows.firstMatch, to: .zero)
        try check(page)
    }

    func testEveryPageOfTheSidebar() throws {
        continueAfterFailure = true
        open("overview")
        expect(front: "Overview")
        resize(app.windows.firstMatch, to: .zero)
        let pages = [
            "Overview", "Needs attention", "Transactions", "Spending", "Bills & income", "Budgets",
            "Investments", "Accounts",
        ]
        for (index, page) in pages.enumerated() {
            app.typeKey("\(index + 1)", modifierFlags: .command)
            expect(front: page)
            try check(page)
        }
    }

    func testEveryKindOfAccount() throws {
        continueAfterFailure = true
        for name in ["Checking", "Savings", "Example Card", "Mortgage", "Home"] {
            try smallest("account:\(name)")
        }
    }

    func testInvestments() throws {
        continueAfterFailure = true
        for page in [
            "investments", "holding:Retirement Plan:EXTM", "account:Roth IRA",
        ] { try smallest(page, scene: "investments") }
        open("investments", scene: "investments")
        for view in ["Performance", "Allocation", "Tax"] {
            app.menuBars.menuBarItems["View"].click()
            app.menuBars.menuBarItems["View"].menuItems[view].firstMatch.click()
            // Again for each: a view that needs more room makes the window larger.
            resize(app.windows.firstMatch, to: .zero)
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 2))
            try check(view)
        }
    }
}
