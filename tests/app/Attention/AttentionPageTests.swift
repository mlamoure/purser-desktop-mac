import AppKit
import SwiftUI
import Testing

@testable import PurserKit

/// The page on the synthetic household, in a window that is never put on screen.
@MainActor @Suite struct AttentionPageTests {
    private final class Went: Navigator {
        var routes: [Route] = []
        func go(_ route: Route) { routes.append(route) }
        func openInNewWindow(_ route: Route) {}
        func openInNewTab(_ route: Route) {}
        func search(for text: String) {}
        func pageChanged() {}
    }

    @MainActor private struct Bench {
        let page: AttentionPage
        let window: NSWindow
        let went: Went

        var model: AttentionModel { page.model! }
        var table: AttentionTable { page.list.table }
        var openLine: AttentionList.Line? { page.list.lines.first(where: \.isOpen) }

        func press(_ key: NSEvent.SpecialKey) throws {
            let text = String(key.unicodeScalar)
            let event = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: text,
                    charactersIgnoringModifiers: text, isARepeat: false, keyCode: 0))
            if !window.performKeyEquivalent(with: event) {
                window.firstResponder?.keyDown(with: event)
            }
        }
    }

    private func open(
        _ route: Route = .attention, size: NSSize = NSSize(width: 960, height: 700),
        saved: Data? = nil
    ) async throws -> Bench {
        let session = AppSession(
            options: LaunchOptions(environment: [
                "PURSER_SYNTHETIC": "1", "PURSER_SYNTHETIC_ROWS": "20",
            ]), openURL: { _ in })
        session.start()
        try await until { session.stage == .signedIn && session.today != nil }
        let went = Went()
        let page = AttentionPage(
            route: route, context: PageContext(session: session, navigator: went))
        if let saved { page.restoreState(saved) }
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentViewController = page
        window.setContentSize(size)
        page.viewWillAppear()
        let bench = Bench(page: page, window: window, went: went)
        try await until {
            window.layoutIfNeeded()
            // The pair is known once both its matches are read, and a type still being read may put
            // an item before those that are listed. The list follows the model a moment later.
            return page.model?.groups.contains(where: \.isReading) == false
                && page.list.lines.compactMap(\.item?.id) == page.model?.items.map(\.id)
                && page.list.lines.first(where: \.isOpen)?.id == page.model?.openID
                && page.list.lines.contains { $0.item?.pairing != nil || saved != nil }
                && !page.list.lines.contains {
                    if case .message(_, let message) = $0 { !message.canTryAgain } else { false }
                }
        }
        window.makeFirstResponder(page.list.table)
        return bench
    }

    private func until(
        _ location: SourceLocation = #_sourceLocation, _ isTrue: () throws -> Bool
    ) async throws {
        try #require(try await happens(isTrue), "not in time", sourceLocation: location)
    }

    @Test func arrowsStepFromItemToItemOverTheHeadings() async throws {
        let bench = try await open()
        let items = bench.page.list.lines.compactMap(\.item?.id)
        #expect(bench.openLine?.id == items[0])
        for item in items.dropFirst() {
            try bench.press(.downArrow)
            #expect(bench.openLine?.id == item)
            #expect(bench.table.selectedRow == bench.page.list.lines.firstIndex(where: \.isOpen))
        }
        try bench.press(.downArrow)
        #expect(bench.openLine?.id == items.last)
        try bench.press(.upArrow)
        #expect(bench.openLine?.id == items[items.count - 2])
    }

    @Test func onlyTheOpenRowIsTallAndNothingIsCutOff() async throws {
        let bench = try await open()
        for id in bench.page.list.lines.compactMap(\.item?.id) {
            bench.model.open(id)
            bench.page.update()
            bench.window.layoutIfNeeded()
            for (row, line) in bench.page.list.lines.enumerated() where line.item != nil {
                let height = bench.table.rect(ofRow: row).height
                if line.isOpen {
                    #expect(height > 40, "\(id)")
                } else {
                    #expect(height == AttentionList.lineHeight, "\(line.id)")
                }
            }
        }
    }

    @Test func returnDecidesAndTheNextItemOpens() async throws {
        let bench = try await open()
        let match = try #require(
            bench.model.items.first { $0.title == "Birch Music School" })
        bench.model.open(match.id)
        bench.page.update()
        try bench.press(.carriageReturn)
        try await until { bench.model.item(match.id)?.canUndo == true }
        // The amount differs, so it asks about the schedule first. Return is No Thanks.
        try await until { bench.openLine?.item?.followUp != nil }
        try bench.press(.carriageReturn)
        try await until { bench.openLine != nil && bench.openLine?.id != match.id }
        #expect(bench.window.firstResponder === bench.table)
        #expect(bench.window.undoManager?.canUndo != true, "⌘Z is about typing only")
        // Its Undo button takes it back, as on the web.
        let decided = try #require(bench.model.item(match.id))
        bench.page.list.actions.perform(.undo, decided)
        try await until { bench.model.item(match.id)?.status == nil }
    }

    @Test func aBatchIsTakenBackItemByItem() async throws {
        let bench = try await open()
        let section = try #require(bench.model.groups.first { $0.bulkCount > 1 })
        bench.page.list.actions.confirmSmall(section)
        func decided() -> [AttentionItem] { bench.model.items.filter(\.canUndo) }
        try await until { decided().count == section.bulkCount }
        #expect(bench.window.undoManager?.canUndo != true, "⌘Z is about typing only")
        for item in decided() { bench.page.list.actions.perform(.undo, item) }
        try await until {
            bench.model.groups.first { $0.id == section.id }?.bulkCount == section.bulkCount
        }
    }

    @Test func returnGoesIntoWhatNeedsAnAnswer() async throws {
        let bench = try await open()
        let pair = try #require(bench.model.items.first { $0.pairing != nil })
        bench.model.open(pair.id)
        bench.page.update()
        bench.window.layoutIfNeeded()
        try bench.press(.carriageReturn)
        #expect(bench.window.firstResponder is RadioChoice)
        #expect(bench.table.hasKeyboard)
        bench.window.firstResponder?.tryToPerform(#selector(NSResponder.cancelOperation), with: nil)
        #expect(bench.window.firstResponder === bench.table)
    }

    @Test func theLevelsAreTheViewsAndAnAccountNarrowsThem() async throws {
        let bench = try await open()
        #expect(bench.page.views.map(\.id) == ["all", "attention", "recommendations", "done"])
        #expect(bench.page.views[0].title == "All")
        #expect(bench.page.views[1].title == "Needs Attention (\(bench.model.count(.attention)))")
        let all = bench.page.list.lines.count
        bench.page.currentView = "done"
        try await until { bench.page.list.lines.count < all }
        #expect(bench.model.groups.allSatisfy { $0.level == .done })
    }

    @Test func sortByIsThePagesOwn() async throws {
        let bench = try await open()
        #expect(bench.page.sortChoices.map(\.title).first == "Oldest First")
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        item.representedObject = "difference"
        bench.table.sortTableByColumn(item)
        #expect(bench.model.sort == .difference)
        #expect(bench.page.sort?.column == "difference")
    }

    @Test func aLinkOpensItsItem() async throws {
        let first = try await open()
        let last = try #require(first.model.items.last)
        let bench = try await open(.attentionItem(type: last.type, item: last.id))
        try await until { bench.openLine != nil }
        #expect(bench.openLine?.id == last.id)
    }

    @Test func thePageComesBackAsItWas() async throws {
        let first = try await open()
        first.page.currentView = "recommendations"
        first.page.sort(by: "confidence")
        let saved = try #require(first.page.saveState())
        let bench = try await open(saved: saved)
        #expect(bench.page.currentView == "recommendations")
        #expect(bench.model.sort == .confidence)
    }

    @Test func theOpenItemAndThePlaceComeBack() async throws {
        let size = NSSize(width: 700, height: 320)
        let first = try await open(size: size)
        let last = try #require(first.model.items.last { $0.status == nil })
        first.model.open(last.id)
        try await until { first.openLine?.id == last.id }
        first.window.layoutIfNeeded()
        let place = try #require(first.page.list.place)
        #expect(place.index > 0)
        let saved = try #require(first.page.saveState())
        let bench = try await open(size: size, saved: saved)
        #expect(bench.openLine?.id == last.id)
        #expect(bench.page.list.place?.id == place.id)
        #expect(abs((bench.page.list.place?.offset ?? 99) - place.offset) < 2)
        // Before anything is read there is nothing better to save than what was given.
        let model = try #require(first.model.openItem)
        #expect(model.id == last.id)
    }

    @Test func whereTheOpenItemIsGoneTheOneInItsPlaceOpens() async throws {
        let first = try await open()
        let count = first.model.items.count
        let bench = try await open()
        bench.model.restore(open: .init(id: "gone", place: 2))
        try await until { bench.openLine?.id == bench.model.items[2].id }
        bench.model.restore(open: .init(id: "gone", place: count + 50))
        try await until { bench.openLine?.id == bench.model.items.last?.id }
        // One that the person had closed stays closed.
        bench.model.restore(open: .init(id: nil, place: 0))
        try await until { bench.openLine == nil }
    }

    @Test func theCommandsAreTheOpenItems() async throws {
        let bench = try await open()
        let match = try #require(
            bench.model.items.first { $0.title == "Birch Music School" })
        bench.model.open(match.id)
        #expect(bench.page.canPerform(.confirmMatch) && bench.page.canPerform(.notThisOne))
        #expect(!bench.page.canPerform(.newSchedule))
        let titles = try #require(bench.page.decisions?.menu(for: match.id)).items.map(\.title)
        #expect(titles.contains("Confirm Match") && titles.contains("Not This One"))
        let price = try #require(bench.model.items.first { !$0.prices.isEmpty })
        bench.model.open(price.id)
        #expect(!bench.page.canPerform(.confirmMatch) && !bench.page.canPerform(.notThisOne))
    }

    @Test func tabGoesFromTheSidebarToTheList() async throws {
        let session = AppSession(
            options: LaunchOptions(environment: [
                "PURSER_SYNTHETIC": "1", "PURSER_SYNTHETIC_ROWS": "20",
            ]), openURL: { _ in })
        session.start()
        let controller = MainWindowController(
            session: session, windows: MainWindows(session: session, start: nil),
            state: WindowState(.overview), start: nil)
        let window = try #require(controller.window)
        try await until { session.stage == .signedIn && session.today != nil }
        controller.go(.attention)
        let page = try #require(controller.page as? AttentionPage)
        // A window that is never shown does not say so itself.
        page.viewWillAppear()
        page.viewDidAppear()
        try await until {
            window.layoutIfNeeded()
            return page.list.lines.contains { $0.item?.pairing != nil }
        }
        let sidebar = try #require(window.contentView.flatMap(outline))
        window.makeFirstResponder(sidebar)
        window.selectNextKeyView(nil)
        #expect(page.list.table.hasKeyboard)
        // From the sidebar, View › Sort By is the list's too.
        window.makeFirstResponder(sidebar)
        let sort = controller.supplementalTarget(
            forAction: #selector(TableCommands.sortTableByColumn), sender: nil)
        #expect(sort as? AttentionTable === page.list.table)
    }

    @Test func eachPlaceIsWhereTheWebGoes() async throws {
        let bench = try await open()
        let places: [(AttentionPlace, Route)] = [
            (.row(account: "a", transaction: "t"), .account("a", transaction: "t")),
            (.review(account: "a"), .register("a", RegisterFilters(needsReview: true))),
            (.notCleared(account: "a"), .register("a", RegisterFilters(view: .notCleared))),
            (.search("acme", account: "a"), .register("a", RegisterFilters(search: "acme"))),
            (.search("acme", account: nil), .transactionsSearch("acme")),
            (.schedule("s"), .schedule("s", occurrence: nil)),
        ]
        for (place, route) in places {
            bench.page.decisions?.go(place)
            #expect(bench.went.routes.last == route)
        }
    }

    @Test func goToScheduleGoesToTheItemsSchedule() async throws {
        let bench = try await open()
        let bill = try #require(
            bench.model.items.first { bench.model.linkedSchedule($0.id) != nil })
        bench.model.open(bill.id)
        bench.page.perform(.goToSchedule)
        let schedule = try #require(bench.model.linkedSchedule(bill.id))
        #expect(bench.went.routes == [.schedule(schedule, occurrence: nil)])
    }

    /// The button used to open the split editor, which has nothing to show for a schedule.
    @Test func editFirstOpensTheRecommendedSchedulesForm() async throws {
        let bench = try await open()
        let item = try #require(
            bench.model.items.first { $0.type == "recommended_schedules" })
        bench.page.decisions?.run(.editFirst, on: item.id)
        try await until { bench.window.attachedSheet != nil }
        let sheet = try #require(bench.window.attachedSheet)
        Spoken.start()
        let names = ["Create with Edits", "Payee", "Memo", "Repeats"]
        var said: Set<String> = []
        _ = await happens {
            sheet.layoutIfNeeded()
            said = Set(Spoken.all(in: sheet.contentView).map(\.label))
            return said.isSuperset(of: names)
        }
        #expect(said.isSuperset(of: names), "\(said.sorted())")
        func holdsDate(_ view: NSView) -> Bool {
            view is DateField || view.subviews.contains(where: holdsDate)
        }
        #expect(sheet.contentView.map(holdsDate) == true)
        #expect(bench.went.routes.isEmpty)
        bench.window.endSheet(sheet)
    }

    @Test func aTradeRuleIsEditedInItsSheet() async throws {
        let bench = try await open()
        let item = try #require(
            bench.model.items.first { $0.title.hasPrefix("Securities trades on") })
        bench.page.decisions?.run(.editFirst, on: item.id)
        let sheet = try #require(bench.window.attachedSheet)
        Spoken.start()
        let names = ["Create with Edits", "Match on", "How", "Text", "Direction"]
        var said: Set<String> = []
        _ = await happens {
            sheet.layoutIfNeeded()
            said = Set(Spoken.all(in: sheet.contentView).map(\.label))
            return said.isSuperset(of: names)
        }
        #expect(said.isSuperset(of: names), "\(said.sorted())")
        bench.window.endSheet(sheet)
    }

    @Test func theFilterNarrowsTheListToOneType() async throws {
        let bench = try await open()
        let filter = bench.page.filter
        let types = try #require(filter.options.choices.first { $0.id == "type" })
        let late = try #require(bench.model.groups.first { $0.id == "late_bills" })
        #expect(
            types.options.first { $0.value == late.id }?.label == "\(late.title) (\(late.count))")
        filter.filter.choices["type"] = late.id
        #expect(bench.page.list.lines.compactMap(\.item).allSatisfy { $0.type == late.id })
        // It is remembered with the page, and the level's own switch ends it.
        let saved = try #require(bench.page.saveState())
        let again = AttentionPage(route: .attention, context: bench.page.context)
        again.restoreState(saved)
        #expect(again.model?.type == late.id)
        bench.page.currentView = AttentionLevel.recommendations.rawValue
        #expect(filter.filter.choices["type"] == nil)
    }

    @Test func aPaymentIsFoundAndLinkedFromTheKeyboard() async throws {
        let bench = try await open()
        let bill = try #require(
            bench.page.list.lines.compactMap(\.item).first { $0.defaultButton?.action == .find })
        let find = try #require(bench.model.findModel(bill.id))
        var linked: [String] = []
        let sheet = NSWindow(
            contentViewController: NSHostingController(
                rootView: FindSheet(model: find) { linked.append($0) }))
        sheet.isReleasedWhenClosed = false
        try await until {
            sheet.layoutIfNeeded()
            return (sheet.firstResponder as? NSTableView)?.numberOfRows == find.candidates.count
        }
        let table = try #require(sheet.firstResponder as? NSTableView)
        func press(_ key: NSEvent.SpecialKey, _ code: UInt16) throws {
            let text = String(key.unicodeScalar)
            table.keyDown(
                with: try #require(
                    NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                        windowNumber: sheet.windowNumber, context: nil, characters: text,
                        charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)))
        }
        #expect(find.selection == nil && linked.isEmpty)
        try press(.downArrow, 125)
        try await until { find.selection != nil }
        // The button is enabled once the sheet has drawn the choice.
        try await until {
            sheet.layoutIfNeeded()
            if linked.isEmpty { try? press(.carriageReturn, 36) }
            return !linked.isEmpty
        }
        #expect(linked.first == find.candidates.first?.id)
    }

    @Test func aPriceIsTypedAndRecordedWithReturn() async throws {
        let bench = try await open(.attentionItem(type: "stale_prices", item: nil))
        try await until { bench.openLine?.item?.type == "stale_prices" }
        let item = try #require(bench.openLine?.item)
        bench.window.makeFirstResponder(bench.table)
        try bench.press(.carriageReturn)
        let editor = try #require(bench.window.firstResponder as? NSTextView)
        editor.insertText("121.50", replacementRange: editor.selectedRange())
        // The key goes to the field, which passes it on once its editing has ended.
        let key = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: bench.window.windowNumber, context: nil, characters: "\r",
                charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        func pressReturn() {
            NSApp.postEvent(key, atStart: true)
            let next = NSApp.nextEvent(
                matching: .keyDown, until: nil, inMode: .default, dequeue: true)
            if let next { bench.window.firstResponder?.keyDown(with: next) }
        }
        // The button is enabled once the row has drawn the price.
        try await until {
            bench.window.layoutIfNeeded()
            guard let now = bench.model.item(item.id) else { return false }
            if now.prices.allSatisfy({ $0.status != nil }) { return true }
            if !now.isBusy, bench.window.firstResponder is NSTextView { pressReturn() }
            return false
        }
    }

    private func outline(in view: NSView) -> NSOutlineView? {
        view as? NSOutlineView ?? view.subviews.lazy.compactMap(outline).first
    }
}
