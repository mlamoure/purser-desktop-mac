import Foundation
import PurserAPI
import Testing

@testable import PurserKit

/// The whole way from a question to its result, against the synthetic server with an agent the
/// test plays by hand.
@MainActor @Suite struct AgentStoreTests {
    @MainActor private struct App {
        let session: AppSession
        let backend: SyntheticBackend
        var store: AgentStore { session.agent }
        var agent: SyntheticAgent { backend.agent }
        let row: AgentAnchor
        let rowID: String
        let day: LedgerDay
        let page: Route
    }

    private func withApp(_ part: String = "manual", _ work: (App) async throws -> Void)
        async throws
    {
        try await withMac { mac in
            let backend = SyntheticBackend(rows: 20)
            let session = AppSession(
                connect: mac.launch(), synthetic: backend, syntheticAgent: part)
            let store = session.agent
            session.start()
            await eventually("reads the agent") {
                store.summary != nil && store.settings != nil && store.hasReadThreads
                    && !session.accounts.isEmpty
            }
            let client = try #require(session.client)
            let rows = try await client.get(
                .get("/transactions", query: [("limit", "1")]), as: JSONValue.self)
            let id = try #require(rows["items"]?.elements.first?["id"]?.stringValue)
            let detail = try #require(backend.register.transaction(id))
            let account = try #require(detail.ownPosting?["account_id"]?.stringValue)
            try await work(
                App(
                    session: session, backend: backend,
                    row: AgentAnchor(
                        label: "Transaction · Row",
                        anchor: [
                            "kind": "transaction", "transaction_id": .string(id),
                            "account_id": .string(account),
                        ]), rowID: id,
                    day: try #require(detail["date"]?.stringValue.flatMap(LedgerDay.init)),
                    page: .account(account, transaction: nil)))
        }
    }

    private func isShown(_ conversation: AgentConversation, _ status: AgentRequestStatus) -> Bool {
        conversation.thread?.status == status
    }

    @Test func beforeAnyAgentConnectedNothingCanBeAsked() async throws {
        try await withApp("never") { app in
            #expect(app.store.neverConnected && !app.store.canAsk && app.store.isEnabled)
            #expect(app.store.summary?.words == "Connect your AI agent")
            app.agent.connect()
            await eventually("notices it") { app.store.canAsk }
            #expect(app.store.name == "Ledger Helper")
        }
    }

    @Test func aQuestionIsAnsweredAndSeen() async throws {
        try await withApp { app in
            var announced: [String] = []
            app.store.onAnswer = { announced.append($0.id) }
            let sent = try await app.store.ask(
                .question, "Is this usual?", about: [app.row], on: app.page)
            #expect(sent.status == .queued && app.store.follows.isEmpty)
            let conversation = try #require(app.store.conversation(sent.id))
            await eventually("lists it") { app.store.threads.first?.preview == "Is this usual?" }
            await eventually("pins it") {
                app.store.pins.thread(ofTransaction: app.rowID) == sent.id
            }
            app.agent.claimNext()
            await eventually("works on it") {
                isShown(conversation, .claimed) && conversation.thread?.pickedUpAt != nil
                    && app.store.summary?.words == "Ledger Helper working"
            }
            app.agent.say("Reading the register", in: sent.id)
            app.agent.answer(
                sent.id, "It is.", about: [app.rowID], suggesting: "mark it reviewed")
            await eventually("shows the answer") { isShown(conversation, .answered) }
            await eventually("counts it") { app.store.summary?.unseen == 1 }
            #expect(conversation.thread?.pickedUpAt == nil)
            // Only once the person can see it.
            conversation.isOnScreen = true
            await eventually("is seen") {
                conversation.thread?.seenAt != nil && app.store.summary?.unseen == 0
            }
            await eventually("announces it") { !announced.isEmpty }
            let answer = try #require(conversation.thread?.latestAnswer)
            #expect(answer.suggestedChange == "mark it reviewed")
            await eventually("counts its changes") { conversation.changed(by: answer) == 0 }
            #expect(!conversation.hasChangesToShow)
            // The link tells the row from its payee's others, and opens its register.
            let link = try #require(answer.references.first)
            await eventually("reads the row") {
                app.store.words(for: link).hasSuffix(app.session.values.day(app.day))
            }
            guard case .account(let account, _) = app.page else { return }
            let opens = try await app.store.destination(of: link)
            #expect(opens == .page(.account(account, transaction: app.rowID)))
            #expect(announced == [sent.id], "once")
        }
    }

    @Test func aChangeIsFollowedUntilItsResultIsDismissed() async throws {
        try await withApp { app in
            let sent = try await app.store.ask(
                .change, "Rename it\nplease", about: [app.row], on: app.page)
            let follow = try #require(app.store.follows.first)
            #expect(follow.work == nil && follow.results.isEmpty)
            app.agent.claimNext()
            app.agent.rename(app.rowID, to: "Contoso Coffee (reviewed)")
            await eventually("says how far it is") {
                follow.work == .init(firstLine: "Rename it", changed: 1)
            }
            app.agent.answer(sent.id, "Renamed.", about: [app.rowID], changed: [app.rowID])
            await eventually("is done") { follow.results.first?.changed == 1 }
            #expect(follow.work == nil && follow.results.count == 1)
            let changes = try #require(follow.conversation.changes)
            let record = app.store.record(of: changes)
            #expect(record.total == "Thread total · changed 1")
            #expect(record.changes[0].fields[0].after == "Contoso Coffee (reviewed)")
            #expect(record.changes[0].undo?.hasPrefix("To undo, edit") == true)
            app.store.dismiss(follow.results[0])
            #expect(app.store.follows.isEmpty)
        }
    }

    @Test func aFollowUpKeepsItsOwnModeAndHasItsOwnResult() async throws {
        try await withApp { app in
            let sent = try await app.store.ask(
                .question, "Is this usual?", about: [app.row], on: app.page)
            app.agent.claimNext()
            // Written while the agent works: it goes back to the queue after the answer.
            try await Task.sleep(for: .milliseconds(5))
            try await app.store.reply(to: sent.id, .change, "Then rename it")
            let follow = try #require(app.store.follows.first)
            await eventually("reads it") { follow.conversation.thread?.entries.count == 2 }
            #expect(follow.work == nil, "the agent is still at the question")
            #expect(follow.conversation.thread?.followUpMode == .change)
            app.agent.answer(sent.id, "It is.")
            await eventually("waits again") { isShown(follow.conversation, .queued) }
            app.agent.claimNext()
            await eventually("works on the change") {
                follow.work?.firstLine == "Then rename it"
            }
            app.agent.answer(sent.id, "I may not.", couldNot: true)
            await eventually("is done") { follow.results.first?.answer.couldNot == true }
        }
    }

    @Test func whileTheAgentIsAwayRequestsWaitAndCanBeClearedAndSentAgain() async throws {
        try await withApp("away") { app in
            #expect(app.store.canAsk && app.store.summary?.agent.presence == .disconnected)
            let sent = try await app.store.ask(
                .question, "Is this usual?", about: [app.row], on: app.page)
            let conversation = try #require(app.store.conversation(sent.id))
            await eventually("waits") { app.store.summary?.queued == 1 }
            await eventually("is listed") { !app.store.threads.isEmpty }
            try await app.store.clearQueue()
            await eventually("is cleared") {
                isShown(conversation, .cleared) && app.store.summary?.queued == 0
            }
            await #expect(throws: PurserError.self) {
                try await app.store.reply(to: sent.id, .question, "And now?")
            }
            let again = try await app.store.resend(sent.id)
            #expect(again.id != sent.id && again.status == .queued)
            #expect(again.latestMessage?.text == "Is this usual?")
            app.agent.expireQueue()
            let expired = try #require(app.store.conversation(again.id))
            await eventually("expires") { isShown(expired, .expired) }
            #expect(AgentWords.closed(.expired) == "This request expired.")
        }
    }

    @Test func aRefusalIsTheServersSentence() async throws {
        try await withApp { app in
            app.agent.refuseWrites("The queue is full.")
            do {
                try await app.store.ask(.question, "Hello", about: [app.row], on: app.page)
                Issue.record("was not refused")
            } catch {
                #expect(ErrorWords(error).details?.contains("The queue is full.") == true)
            }
            app.agent.refuseWrites(nil)
            await #expect(throws: PurserError.self) {
                try await app.store.ask(.question, "  ", about: [app.row], on: app.page)
            }
        }
    }

    @Test func aDraftIsKeptUntilItIsSent() async throws {
        try await withApp { app in
            let other = AgentAnchor(label: "Other", anchor: ["kind": "budget_line"])
            let draft = AgentDraft()
            draft.begin(.question, about: [app.row])
            #expect(!draft.canSend && draft.isOpen)
            draft.text = " \n"
            #expect(!draft.canSend)
            draft.text = "Is this usual?"
            draft.cancel()
            #expect(draft.text == "Is this usual?" && draft.items == [app.row])
            draft.add([other, app.row])
            #expect(draft.items == [app.row, other] && !draft.hasRoom(for: [other]))
            // The same row again: what was picked for these words is still there.
            draft.begin(.change, about: [app.row])
            #expect(draft.items == [app.row, other] && draft.mode == .change)
            draft.remove(other)
            app.agent.refuseWrites("The queue is full.")
            #expect(await draft.send(with: app.store, .change, on: app.page) == nil)
            #expect(draft.problem?.details?.contains("The queue is full.") == true)
            #expect(draft.text == "Is this usual?" && draft.canSend)
            app.agent.refuseWrites(nil)
            let sent = try #require(await draft.send(with: app.store, .change, on: app.page))
            #expect(!draft.hasWords && !draft.isOpen && draft.problem == nil)
            // Another row, with no words kept, is a new question.
            draft.begin(.question, about: [app.row])
            draft.begin(.question, about: [other])
            #expect(draft.items == [other])
            draft.cancel()
            #expect(!draft.isOpen)
            draft.text = String(repeating: "é", count: AgentLimits.text + 1)
            draft.begin(.question, about: [other])
            #expect(!draft.canSend)

            let followUp = AgentDraft(followUp: sent)
            followUp.text = "Also"
            followUp.suggest("mark it reviewed")
            followUp.suggest("mark it reviewed")
            #expect(followUp.text == "Also\nmark it reviewed" && followUp.mode == .change)
            #expect(await followUp.send(with: app.store, .change, on: app.page) == sent)
        }
    }

    @Test func aQuestionHasTwentyItemsAtMost() {
        let draft = AgentDraft()
        let items = (1...25).map { AgentAnchor(label: "\($0)", anchor: ["kind": "transaction"]) }
        draft.begin(.question, about: items)
        #expect(draft.items == Array(items.prefix(20)) && !draft.hasRoom(for: [items[24]]))
    }

    @Test func hidingTheToolsHidesThem() async throws {
        try await withApp { app in
            try await app.store.hideTools()
            await eventually("is off") { !app.store.isEnabled && !app.store.canAsk }
        }
    }

    @Test func theQuestionsAreReadOnce() async throws {
        try await withApp { app in
            let holding = AgentAnchor(label: "EXCO", anchor: ["kind": "holding", "symbol": "EXCO"])
            #expect(app.store.suggestions(.question, for: [holding]).isEmpty)
            app.backend.answer("/agent-requests/questions") { request in
                throw SyntheticRefusal.unanswered(request)
            }
            await app.store.readQuestions()
            #expect(app.store.suggestions(.question, for: [holding]).isEmpty)
            app.backend.answer("/agent-requests/questions", fixture: "Agent/questions")
            await app.store.readQuestions()
            #expect(app.store.suggestions(.question, for: [holding]).count == 2)
            #expect(
                app.store.suggestions(.question, for: [holding, app.row])[0] == "Compare these.")
        }
    }

    @Test func theListGoesOnAPageAtATime() async throws {
        try await withApp { app in
            for number in 1...35 {
                try await app.store.ask(.question, "Ask \(number)", about: [app.row], on: app.page)
            }
            await eventually("reads the newest") {
                app.store.threads.first?.preview == "Ask 35"
            }
            while app.store.hasOlderThreads { await app.store.readOlderThreads() }
            #expect(app.store.threads.count == 35 && Set(app.store.threads.map(\.id)).count == 35)
            #expect(app.store.threads.last?.preview == "Ask 1")
            // The newest about a row is the one its sign opens.
            await eventually("pins it") {
                app.store.pins.thread(ofTransaction: app.rowID) == app.store.threads.first?.id
            }
        }
    }

    @Test func itemsOpenWhereTheyAre() async throws {
        try await withApp { app in
            func open(_ anchor: JSONValue) async throws -> AgentDestination {
                try await app.store.destination(of: AgentAnchor(server: anchor))
            }
            let page = try await open(["kind": "page", "route": "/budgets", "title": "Budgets"])
            #expect(page == .page(.budgets))
            let holding = try await open(["kind": "holding", "account_id": "a", "symbol": "EXCO"])
            #expect(holding == .page(.holding(account: "a", symbol: "EXCO")))
            let chart = try await open(["kind": "chart", "chart": "net_worth"])
            #expect(chart == .page(.overview))
            let forecast = try await open([
                "kind": "chart", "chart": "forecast", "account_id": "a", "range": "90",
            ])
            #expect(forecast == .page(.register("a", RegisterFilters(), forecast: 90)))
            let occurrence = try await open([
                "kind": "schedule_item", "schedule_id": "s", "occurrence_date": "2026-12-28",
            ])
            #expect(occurrence == .page(.schedule("s", occurrence: "2026-12-28")))
            let filtered = try await open([
                "kind": "page", "route": "/transactions", "title": "x", "filters": ["q": "water"],
            ])
            #expect(filtered == .page(.transactionsSearch("water")))
            await #expect(throws: AgentItemProblem.noPage) {
                try await open(["kind": "page", "route": "//example.com", "title": "x"])
            }
            let rule = AgentReference(kind: "rule", id: "r", label: "Rule")
            let pane = try await app.store.destination(of: rule)
            #expect(pane == .settings("rules"))
            let schedule = AgentReference(kind: "schedule", id: "s", label: "Rent")
            let bill = try await app.store.destination(of: schedule)
            #expect(bill == .page(.schedule("s", occurrence: nil)))
        }
    }

    @Test func thePlayedAgentAnswersByItself() async throws {
        let agent = SyntheticBackend(rows: 20)
        let purser = PurserClient(agent)
        for mode in ["question", "change"] {
            try await purser.write(
                .json(
                    "POST", "/agent-requests",
                    [
                        "mode": .string(mode), "text": "Look at this",
                        "anchors": [["kind": "page", "route": "/", "title": "Overview"]],
                    ]))
            await agent.agent.playOnce()
        }
        // Its answers are the server's own types.
        let list = try await purser.get(
            .get("/agent-requests"), as: [Components.Schemas.PanelItem].self)
        #expect(list.count == 2 && list.allSatisfy { $0.status.value1 == .answered })
        for item in list {
            let path = "/agent-requests/\(item.id)"
            let thread = try await purser.get(.get(path), as: Components.Schemas.RequestOut.self)
            #expect(thread.anchors[0].value1 != nil && thread.entries.count == 3)
            _ = try await purser.get(
                .get(path + "/changes"), as: Components.Schemas.PanelChangesOut.self)
        }
        _ = try await purser.get(
            .get("/agent-requests/summary"), as: Components.Schemas.Summary.self)
        _ = try await purser.get(
            .get("/config/agent-ui"), as: Components.Schemas.AgentUiConfigOut.self)
    }
}
