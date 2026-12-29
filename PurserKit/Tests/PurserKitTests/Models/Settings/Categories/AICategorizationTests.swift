import Foundation
import Testing

@testable import PurserKit

@Suite struct AICategorizationTests {
    private func settings(
        _ provider: String = "local", _ address: String = "https://model.example.com/v1",
        key: Bool = false
    ) throws -> AISettings {
        AISettings(
            ServerConfig([
                "ai_api_key_set": .bool(key),
                "values": ["ai_provider": .string(provider), "ai_base_url": .string(address)],
            ]))
    }

    @Test func aCheckNeverSendsTheSavedKeyToAnotherAddress() throws {
        let saved = try settings()
        #expect(AIProviderForm.isSame("local", "https://model.example.com/v1/", as: saved))
        #expect(!AIProviderForm.isSame("local", "https://other.example.com/v1", as: saved))
        #expect(!AIProviderForm.isSame("openai", "https://model.example.com/v1", as: saved))
        var form = AIProviderForm(saved)
        #expect(form.check["use_stored_key"] == true)
        form.address = "https://other.example.com/v1"
        #expect(form.check["use_stored_key"] == false)
    }

    @Test func usingTheSavedKeyElsewhereIsSaidBeforeSaving() throws {
        var form = AIProviderForm(try settings("local", "https://first.example.com/v1", key: true))
        #expect(form.keyNote?.contains("Saving uses") == false)
        form.address = "https://second.example.com/v1"
        let note = try #require(form.keyNote)
        #expect(note.contains("https://second.example.com/v1") && note.contains("existing key"))
        form.key = "new-key"
        #expect(form.keyNote == nil)
    }

    /// The saved key must not go where the person meant a typed one to go.
    @Test func aDroppedKeyMustBeTypedAgain() throws {
        var form = AIProviderForm(try settings("openai", "https://first.example.com/v1", key: true))
        form.address = "https://second.example.com"
        #expect(form.problem == nil && form.keyNote != nil, "nothing was typed, and it is said")
        form.key = "new-key"
        for path in ["/", "/v", "/v1", "/v1/"] {
            form.address = "https://second.example.com" + path
            #expect(form.key == "new-key" && form.problem == nil, "\(path)")
        }
        form.address = "https://SECOND.example.com:443/v1"
        #expect(form.key == "new-key", "it is the same server")

        for other in [
            "http://second.example.com/v1", "https://second.example.com:8443/v1",
            "https://third.example.com/v1", "https://second.example.com@third.example.com/v1", "",
        ] {
            form.address = "https://second.example.com/v1"
            form.key = "new-key"
            form.address = other
            #expect(form.key.isEmpty && form.changes["ai_api_key"] == nil, "\(other)")
            #expect(form.problem?.field == "key" && form.keyNote == nil, "\(other)")
        }
        #expect(form.problem?.message == "Enter the key again for this address.")
        form.key = " "
        #expect(form.problem?.field == "key")
        form.key = "other-key"
        #expect(form.problem == nil)
    }

    @Test func theSavedAddressNeedsNoKeyAgain() throws {
        var form = AIProviderForm(try settings("openai", "https://first.example.com/v1", key: true))
        form.key = "new-key"
        form.address = "https://second.example.com/v1"
        #expect(form.problem?.field == "key")
        form.address = "https://first.example.com/v1/"
        #expect(form.problem == nil && form.key.isEmpty)
        form.address = "https://first.example.com/v2"
        #expect(form.problem?.field == "key", "it is not the saved address")
        form.address = "https://first.example.com/v1"
        form.key = "new-key"
        form.provider = "anthropic"
        #expect(form.problem?.message == "Enter the key again for this provider.")
        form.provider = "openai"
        #expect(form.problem == nil)
        form.provider = "anthropic"
        form.provider = "none"
        #expect(form.problem == nil)
    }

    @Test func confidenceIsAPercentage() {
        #expect(AISettings.fraction("85.5%") == Decimal(string: "0.855"))
        #expect(AISettings.fraction("70") == Decimal(string: "0.7"))
        for bad in ["-1", "100.1", "0.01", "inf", "", "5."] {
            #expect(AISettings.fraction(bad) == nil, "\(bad)")
        }
        #expect(AISettings.percent(Decimal(string: "0.855")!, values()) == "85.5")
        #expect(AISettings.percent(Decimal(string: "0.7")!, values()) == "70")
        #expect(AISettings.percent(Decimal(string: "0.855")!, values("de_DE")) == "85,5")
        // What the field shows is what it takes, in any script.
        for region in ["en_US", "de_DE", "fr_CH", "ar_EG", "fa_IR"] {
            let share = Decimal(string: "0.855")!
            #expect(
                AISettings.fraction(AISettings.percent(share, values(region))) == share, "\(region)"
            )
        }
    }

    @Test func paceAndPrivacyInTheWebsWords() throws {
        #expect(AIStatus.days(450, limit: 200) == 3)
        #expect(AIStatus.days(10, limit: 0) == nil)
        #expect(
            AIStatus.willSend("anthropic", count: 450, limit: 200)
                == "450 transactions have no category yet. With this provider saved, Purser sends "
                + "them to Anthropic: up to 200 a day, newest first, starting with the next bank "
                + "sync (about 3 days). To send fewer, lower the daily limit before you save.")
        let status = AIStatus(
            try json(
                #"{"asked_today": 12, "daily_limit": 200, "waiting": 1, "unplaced": 0}"#))
        #expect(
            status.lines == [
                "12 of 200 asked today.",
                "1 transaction with no category is waiting: about 1 day at this limit.",
            ])
        #expect(
            AISettings.destination("local").after
                == "With a model on your own hardware, this stays on your network.")
    }

    @Test func aLocalModelStartsWithoutTheHostedAddress() throws {
        var form = AIProviderForm(try settings("none", AISettings.hostedAddress))
        #expect(form.address.isEmpty && form.problem == nil)
        form.provider = "local"
        #expect(form.problem?.field == "address")
        form.provider = "openai"
        #expect(form.address == AISettings.hostedAddress && form.problem == nil)
        form.provider = "local"
        #expect(form.address.isEmpty)
        form.address = "http://localhost:11434/v1"
        form.timeout = "7.5"
        #expect(form.problem?.message == AISettings.timeoutProblem)
        form.timeout = "120"
        form.model = "example-model"
        #expect(
            form.changes == [
                "ai_provider": "local", "ai_base_url": "http://localhost:11434/v1",
                "ai_model": "example-model", "ai_timeout_seconds": 120,
            ])
        form.provider = "none"
        #expect(form.changes == ["ai_provider": "none"])
    }

    @Test func onlyAHostedProviderSaysWhatWillLeave() throws {
        let status = AIStatus(
            try json(#"{"asked_today": 0, "daily_limit": 200, "waiting": 3, "unplaced": 2}"#))
        var form = AIProviderForm(try settings())
        #expect(form.willSend(status) == nil)
        form.provider = "anthropic"
        #expect(form.willSend(status)?.hasPrefix("5 transactions") == true)
        #expect(form.willSend(nil) == nil)
    }
}
