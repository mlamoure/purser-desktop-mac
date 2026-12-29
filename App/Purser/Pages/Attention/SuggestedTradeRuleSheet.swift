import PurserKit
import SwiftUI

/// Edit & Accept… on a recommended securities-trade rule: which of the account's new rows it marks.
struct SuggestedTradeRuleSheet: View {
    @State var rule: SuggestedTradeRule
    let save: (SuggestedTradeRule) async throws -> Void

    var body: some View {
        FormSheet(
            title: "Securities Trades on \(rule.account)", action: "Create with Edits",
            isReady: { _ in rule.isReady }, save: { try await save(rule) }
        ) {
            Picker("Match on", selection: $rule.field) {
                ForEach(SuggestedTradeRule.Field.allCases, id: \.self) { Text($0.words).tag($0) }
            }
            .accessibilityLabel("Match on")
            Picker("How", selection: $rule.mode) {
                ForEach(SuggestedTradeRule.Mode.allCases, id: \.self) { Text($0.words).tag($0) }
            }
            .accessibilityLabel("How")
            FormRow("Text", field: "match_text") {
                TextField("Text", text: $rule.text).labelsHidden()
            }
            Picker("Direction", selection: $rule.direction) {
                ForEach(SuggestedTradeRule.Direction.allCases, id: \.self) {
                    Text($0.words).tag($0)
                }
            }
            .accessibilityLabel("Direction")
            FormHelp("Creates the rule as a draft; activating it is the next step.")
        }
        .frame(width: 460)
    }
}
