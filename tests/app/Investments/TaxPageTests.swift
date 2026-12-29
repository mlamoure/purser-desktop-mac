import AppKit
import SwiftUI
import Testing

@testable import PurserKit

/// The Tax view of Investments and of an account's page, in windows that are never on the screen.
@MainActor @Suite(.serialized) struct TaxPageTests {
    private static let taxable = "285376b8-fb4e-53ed-8bb5-9dab6baf6652"
    private static let index = "19e8165c-eaee-43a2-b269-8cd340abe90a"
    private let home: InvestmentsHarness

    init() async throws { home = try await InvestmentsHarness(scene: .investmentsTax) }

    private func open(
        size: NSSize = NSSize(width: 1000, height: 760), state: Data? = nil
    ) async throws -> (InvestmentsPage, TaxController) {
        let page = home.open(InvestmentsPage.self, .investments, state: state, size: size)
        if state == nil { page.currentView = "tax" }
        let view = try #require(page.current as? TaxController)
        await home.wait("the tax view") {
            view.lists.unsold.rows.count > 1 && view.lists.sold.rows.count > 1
        }
        page.view.window?.layoutIfNeeded()
        return (page, view)
    }

    private func names(_ table: TaxLists.Table) -> [String] {
        (0..<table.table.numberOfRows).compactMap {
            table.row(atTableRow: $0).flatMap { ($0.cells[.holding] ?? $0.cells[.sold])?.text }
        }
    }

    private func isShown(_ column: TaxColumn, in table: TaxLists.Table) -> Bool {
        table.table.tableColumn(withIdentifier: .init(column.rawValue))?.isHidden == false
    }

    @Test func theYearIsChosenInTheToolbarBesideTheAccounts() async throws {
        let (page, view) = try await open()
        let stack = try #require(page.toolbarFilter as? NSStackView)
        #expect(stack.arrangedSubviews.count == 2 && page.toolbarFilter === stack)
        #expect(isShown(.washSale, in: view.lists.sold))
        // And in the panel of View › Filter…, for a toolbar without room.
        #expect(page.filterPanel != nil)
        let taxed = home.open(AccountPage.self, .account(Self.taxable, transaction: nil))
        await home.wait("its views") { taxed.views.contains { $0.id == "tax" } }
        taxed.currentView = "tax"
        await home.wait("its years") { taxed.toolbarFilter != nil }
        #expect(taxed.filterPanel != nil)
        view.model.chosenYear = 2025
        await home.wait("2025") { view.lists.sold.rows.count == 2 }
        // No sale of that year has one.
        #expect(!isShown(.washSale, in: view.lists.sold))
        page.currentView = "holdings"
        #expect((page.toolbarFilter as? NSStackView)?.arrangedSubviews.count == 1)
    }

    /// Ids and layout, and no name and no amount.
    @Test func whatIsKeptOfTheViewIsNotPersonal() async throws {
        let (page, view) = try await open()
        for table in view.lists.all {
            table.table.selectAll(nil)
            table.outline?.expandItem(nil, expandChildren: true)
        }
        func texts(_ value: Any) -> [String] {
            switch value {
            case let text as String:
                [text]
                    + (Data(base64Encoded: text)
                        .flatMap { try? JSONSerialization.jsonObject(with: $0) }.map(texts) ?? [])
            case let list as [Any]: list.flatMap(texts)
            case let object as [String: Any]: object.flatMap { [$0.key] + texts($0.value) }
            default: []
            }
        }
        let state = try #require(page.saveState())
        let saved = texts(try JSONSerialization.jsonObject(with: state))
        #expect(saved.count > 5)
        let amount = try Regex(#"\d+\.\d\d\b"#)
        for text in saved {
            #expect(text.firstMatch(of: amount) == nil, "saves \(text)")
            for word in ["Example", "Brokerage", "Stock Plan", "$"] {
                #expect(!text.contains(word), "saves \(text)")
            }
        }
    }

    @Test func theTotalsByTermStayAtTheFootInEitherOrder() async throws {
        let (_, view) = try await open()
        let sold = view.lists.sold
        let foot = Array(names(sold).suffix(3))
        #expect(foot == ["Short-term", "Long-term", "No term"])
        let given = names(sold)
        sold.sort(by: "gain")
        #expect(Array(names(sold).suffix(3)) == foot)
        let gains = sold.given.count
        #expect(names(sold).count == gains && Set(names(sold)) == Set(given))
        sold.sort(by: "gain")
        #expect(Array(names(sold).suffix(3)) == foot)
    }

    @Test func aHoldingOpensToItsLotsAndThePageGrows() async throws {
        let (_, view) = try await open()
        let unsold = view.lists.unsold
        let outline = try #require(unsold.outline)
        let before = names(unsold)
        let height = view.lists.unsoldSize.height
        #expect(before.last == "Total" && height == unsold.fittedHeight)
        let index = try #require(before.firstIndex(of: "EXTM"))
        outline.expandItem(outline.item(atRow: index))
        await home.wait("its lots") { names(unsold).count > before.count + 1 }
        #expect(!names(unsold).contains("Loading lots…"))
        await home.wait("the height") {
            view.lists.unsoldSize.height == unsold.fittedHeight
                && view.lists.unsoldSize.height >= height + 48
        }
        // Lots keep their order under the holding they are of.
        let lots = Array(
            names(unsold)[(index + 1)..<(names(unsold).count - before.count + index + 1)])
        unsold.sort(by: "value")
        let at = try #require(names(unsold).firstIndex(of: "EXTM"))
        #expect(Array(names(unsold)[(at + 1)..<(at + 1 + lots.count)]) == lots)
        #expect(names(unsold).last == "Total")
        outline.collapseItem(outline.item(atRow: at))
        await home.wait("the height again") { view.lists.unsoldSize.height == height }
    }

    @Test func theLotsAreAFlatTableWithTheirTerm() async throws {
        let (_, view) = try await open()
        let last = try #require(
            view.lists.unsold.table.tableColumn(withIdentifier: .init("lots")))
        #expect(last.title == "Lots")
        view.model.view = .losses
        await home.wait("the losses") { last.title == "Term" }
        #expect(view.lists.unsold.given.allSatisfy { $0.children == nil })
        #expect(
            view.lists.unsold.given.allSatisfy { row in
                row.isTotal
                    || [TaxColumn.shortTerm, .longTerm].contains {
                        row.cells[$0]?.text.hasPrefix("-") == true
                    }
            })
    }

    @Test func aRowIsWhatTheCommandsAndTheAgentAreAbout() async throws {
        let (page, view) = try await open()
        #expect(page.agentAnchor?.label == "Tax view for 2026")
        #expect(page.toolbarCommands == [.exportFile] && page.canPerform(.exportFile))
        #expect(page.canPerform(.whatIfISell) && !page.canPerform(.addPosition))
        let row = try #require(view.lists.unsold.given.first { $0.canEstimate })
        view.pointedAt = row
        #expect(page.canPerform(.importLots) && page.canPerform(.useSelectionForFind))
        #expect(page.agentAnchors.map(\.label) == [row.anchor?.label])
        view.pointedAt = nil
        let titles = view.menu(for: [row])?.items.map(\.title) ?? []
        #expect(titles.contains("What If I Sell…") && titles.contains("Open Holding"))
        view.open(row)
        #expect(
            home.went == [.holding(account: row.account ?? "", symbol: row.symbol ?? "")])
        let total = try #require(view.lists.unsold.given.last)
        #expect(view.menu(for: [total])?.items.contains { $0.title == "Open Holding" } != true)
    }

    @Test func theFileIsTheServersUnchanged() async throws {
        let (page, view) = try await open()
        #expect(
            TaxController.exportPanel(named: view.model.exportName).nameFieldStringValue
                .hasPrefix("purser-sales-2026"))
        let file = FileManager.default.temporaryDirectory.appending(
            path: "\(UUID().uuidString).csv")
        defer { try? FileManager.default.removeItem(at: file) }
        view.export(to: file)
        await home.wait("the file") {
            ((try? Data(contentsOf: file)) ?? Data()).count > 0 && page.canPerform(.exportFile)
        }
        let expected = try await view.model.export()
        #expect(try Data(contentsOf: file) == expected && !expected.isEmpty)
    }

    @Test func thePageComesBackAsItWas() async throws {
        let (page, view) = try await open()
        view.model.chosenYear = 2025
        view.model.view = .lot
        await home.wait("the lots") {
            view.lists.unsold.table.tableColumn(withIdentifier: .init("lots"))?.title == "Term"
        }
        let state = try #require(page.saveState())
        let (again, tax) = try await open(state: state)
        #expect(again.currentView == "tax")
        #expect(tax.model.chosenYear == 2025 && tax.model.view == .lot)
    }

    /// Every figure is whole and stands in its column, in any window and any year.
    @Test func theColumnsFollowTheWindow() async throws {
        let (page, view) = try await open()
        let window = try #require(page.view.window)
        for year in [2026, 2025, 2026] {
            view.model.chosenYear = year
            await home.wait("\(year)") {
                view.lists.sold.rows.count == (year == 2026 ? 6 : 2) && !view.model.soldIsStale
            }
            for width in [560.0, 920, 1300, 700] {
                window.setContentSize(NSSize(width: width, height: 1200))
                window.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(100))
                window.layoutIfNeeded()
                for table in view.lists.all {
                    #expect(home.cutFigures(in: table.table) == [], "\(year) at \(width)")
                    #expect(home.strayCells(in: table.table) == [], "\(year) at \(width)")
                }
            }
        }
    }

    // MARK: Which accounts have it

    @Test func onlyATaxedAccountHasATaxView() async throws {
        let page = home.open(AccountPage.self, .account(Self.taxable, transaction: nil))
        await home.wait("the views") { page.views.contains { $0.id == "tax" } }
        page.currentView = "tax"
        let view = try #require(page.shownOwnView as? TaxController)
        await home.wait("its holdings") { view.lists.unsold.rows.count > 1 }
        #expect(page.canPerform(.exportFile) && page.canPerform(.importLots))
        #expect(Set(view.lists.unsold.given.compactMap { $0.account }) == [Self.taxable])
        #expect(page.toolbarFilter != nil)
        let ira = home.open(AccountPage.self, .account(InvestmentsHarness.ira, transaction: nil))
        await home.wait("its views") { ira.views.contains { $0.id == "holdings" } }
        #expect(!ira.views.contains { $0.id == "tax" })
    }

    @Test func whatIfISellIsForAHoldingOfATaxedAccount() async throws {
        let taxed = home.open(HoldingPage.self, .holding(account: Self.index, symbol: "EXIN"))
        let untaxed = home.open(
            HoldingPage.self, .holding(account: InvestmentsHarness.ira, symbol: "EXIN"))
        await home.wait("both") { taxed.canPerform(.importLots) && untaxed.canPerform(.importLots) }
        await home.wait("the estimate") { taxed.canPerform(.whatIfISell) }
        #expect(!untaxed.canPerform(.whatIfISell))
    }

    /// A holding without lots says so, and is where its lots are brought in.
    @Test func theLotsThatAreMissingAreImportedFromTheEstimate() async throws {
        Spoken.start()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        SellSheet.open(
            scope: .all, account: Self.taxable, symbol: "EXBD", session: home.session, in: window)
        let sheet = try #require(window.attachedSheet)
        await home.wait("the button") {
            sheet.contentView?.layoutSubtreeIfNeeded()
            return Spoken.press("Import Lots…", in: sheet.contentView)
        }
        await home.wait("the import, over the estimate") { sheet.attachedSheet != nil }
        #expect(sheet.attachedSheet?.contentView?.accessibilityLabel() == "Import Lots")
        window.endEverySheet()
    }

    /// Three lots stand in the sheet whole, without a scroll bar over them.
    @Test func theLotsOfAnEstimateFitInItsSheet() async throws {
        let model = try #require(
            SellEstimateModel(
                scope: .all, account: Self.taxable, symbol: "EXTM", session: home.session))
        model.start()
        defer { model.stop() }
        await home.wait("the estimate") { model.rows.count == 3 }
        let host = NSHostingView(
            rootView: LotsUsedTable(rows: model.rows).frame(width: 520)
                .environment(\.tableDefaults, home.session.preferences))
        host.frame.size = host.fittingSize
        let window = NSWindow(
            contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> NSTableView? {
            view as? NSTableView ?? view.subviews.lazy.compactMap(find).first
        }
        let table = try #require(find(host))
        let clip = try #require(table.enclosingScrollView?.contentView.bounds.size)
        #expect(table.frame.width <= clip.width + 0.5, "\(table.frame.width) in \(clip.width)")
        let end = table.rect(ofRow: table.numberOfRows - 1).maxY
        #expect(
            end + (table.headerView?.frame.height ?? 0) <= clip.height + 0.5,
            "\(end) in \(clip.height)")
    }

    @Test func withoutATaxedAccountThereIsNothingToChooseOrExport() async throws {
        let home = try await InvestmentsHarness(scene: .investments)
        home.session.preferences.set("retirement", forKey: "unused")
        let page = home.open(InvestmentsPage.self, .investments)
        page.choices.group = "retirement"
        page.currentView = "tax"
        let view = try #require(page.current as? TaxController)
        await home.wait("the answer") { view.model.hasRead || view.model.problem != nil }
        if view.model.hasNoTaxable {
            #expect(page.toolbarCommands == [] && !page.canPerform(.whatIfISell))
            #expect(view.toolbarFilter == nil)
        }
    }
}
