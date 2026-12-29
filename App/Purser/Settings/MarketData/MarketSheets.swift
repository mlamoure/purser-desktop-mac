import PurserKit
import SwiftUI

/// The words on a provider's own terms, with the link in them.
private struct TermsText: View {
    let provider: String

    var body: some View {
        if let found = PriceProvider.find(provider) {
            if !found.help.isEmpty { SettingHelp(found.help) }
            SettingHelp(terms(found))
        }
    }

    private func terms(_ provider: PriceProvider) -> AttributedString {
        var link = AttributedString(provider.terms.link)
        link.link = provider.termsPage
        link.foregroundColor = .accentColor
        return AttributedString(provider.terms.before) + link
            + AttributedString(provider.terms.after)
    }
}

/// Who is asked for the prices of stocks and funds. A new key is saved only after its test passes.
struct StockProviderSheet: View {
    @State var form: StockProviderForm
    let model: MarketModel
    let work: PaneWork

    @State private var check = ProviderCheck()
    @Environment(\.values) private var values

    var body: some View {
        FormSheet(
            title: "Stocks and Funds", action: "Save", isReady: { _ in !check.isRunning },
            save: { try await work.commit { try await model.save(form) } }
        ) {
            picker("Provider", $form.provider, PriceProvider.stocks)
            TermsText(provider: form.provider)
            if form.provider != "none" {
                key("API key", $form.key, isSet: form.hasKey)
                test("Test Connection", fallback: false)
                picker("Fallback provider", $form.fallback, form.fallbacks)
                TermsText(provider: form.fallback)
                if form.fallback != "none" {
                    key("Fallback API key", $form.fallbackKey, isSet: form.hasFallbackKey)
                    test("Test Fallback", fallback: true)
                }
            }
            CheckWords(check: check)
        }
        .environment(\.settingHelpWidth, 350)
        .frame(width: 520)
        .onChange(of: form) { check.clear() }
    }

    private func picker(
        _ label: String, _ choice: Binding<String>, _ providers: [String]
    ) -> some View {
        Picker(label, selection: choice) {
            ForEach(providers, id: \.self) { Text(values.choice(.priceProvider, $0)).tag($0) }
        }
        .accessibilityLabel(label)
    }

    private func key(_ label: String, _ text: Binding<String>, isSet: Bool) -> some View {
        SecureField(
            label, text: text, prompt: Text(isSet ? "enter a new key to replace" : "not set")
        )
        .accessibilityLabel("\(label), \(isSet ? "set" : "not set")")
    }

    private func test(_ title: String, fallback: Bool) -> some View {
        Button(title) { check.run { try await model.test(form, fallback: fallback) } }
            .disabled(check.isRunning || !form.canTest(fallback: fallback))
    }
}

/// Who is asked for the prices of coins. No key goes with it.
struct CryptoProviderSheet: View {
    let saved: String
    @State var provider: String
    let model: MarketModel
    let work: PaneWork

    @State private var check = ProviderCheck()

    var body: some View {
        FormSheet(
            title: "Crypto", action: "Save",
            isReady: { _ in provider != saved && !check.isRunning },
            save: { try await work.commit { try await model.save(crypto: provider) } }
        ) {
            Picker("Provider", selection: $provider) {
                Text("Off").tag("none")
                Text("Coinbase").tag("coinbase")
            }
            .accessibilityLabel("Provider")
            TermsText(provider: provider)
            if provider != "none" {
                Button("Test Crypto Prices") { check.run { try await model.testCrypto() } }
                    .disabled(check.isRunning)
            }
            CheckWords(check: check)
        }
        .environment(\.settingHelpWidth, 310)
        .frame(width: 460)
    }
}

/// A test that runs while its sheet is open.
@MainActor @Observable private final class ProviderCheck {
    private(set) var isRunning = false
    private(set) var result: TestResult?
    private(set) var failure: ErrorWords?

    func clear() {
        result = nil
        failure = nil
    }

    func run(_ test: @escaping () async throws -> TestResult) {
        guard !isRunning else { return }
        isRunning = true
        clear()
        Task {
            do {
                let said = try await test()
                result = said
                AccessibilityNotification.Announcement(said.words).post()
            } catch {
                failure = ErrorWords(error)
            }
            isRunning = false
        }
    }
}

private struct CheckWords: View {
    let check: ProviderCheck

    var body: some View {
        if check.isRunning { ProgressView().controlSize(.small).accessibilityLabel("Testing") }
        if let result = check.result { TestWords(result: result) }
        if let failure = check.failure { FailureView(words: failure) }
    }
}

/// One symbol's tickers, its type, and whether it is fetched.
struct SymbolSheet: View {
    @State var form: SymbolForm
    let save: (SymbolForm) async throws -> Void

    var body: some View {
        FormSheet(
            title: form.isNew ? "New Symbol Setting" : "Settings of \(form.symbol)",
            action: "Save Symbol", field: { _ in "symbol" },
            isReady: { _ in form.problem == nil }, save: { try await save(form) }
        ) {
            if form.isNew {
                FormRow("Symbol", field: "symbol") {
                    TextField("Symbol", text: $form.symbol, prompt: Text("VOD"))
                        .labelsHidden()
                    if !form.symbol.isEmpty, let problem = form.problem { ProblemText(problem) }
                }
            }
            Picker("Type", selection: $form.isCrypto) {
                Text("Stock or fund").tag(false)
                Text("Crypto").tag(true)
            }
            .accessibilityLabel("Type")
            if form.isCrypto {
                field("Coinbase pair", $form.coinbase, "e.g. BTC-USD")
                SettingHelp(form.pairHelp)
            } else {
                field("Tiingo ticker", $form.tiingo, "its own spelling")
                field("EODHD ticker", $form.eodhd, "e.g. VOD.LSE")
            }
            Toggle("Don't fetch prices for this symbol", isOn: $form.isSkipped)
            SettingHelp("You'll enter its prices yourself.")
            if form.isSkipped {
                Toggle(
                    "Also remove the prices already fetched for it (the ones you entered stay)",
                    isOn: $form.dropsFetched)
            }
        }
        .environment(\.settingHelpWidth, 310)
        .frame(width: 460)
    }

    private func field(_ label: String, _ text: Binding<String>, _ prompt: String) -> some View {
        TextField(label, text: text, prompt: Text(prompt)).accessibilityLabel(label)
    }
}
