import Foundation

/// What the AI model said about one row's category.
struct ModelAnswer: Decodable, Hashable, Sendable {
    let outcome: String
    let category: String?
    let newCategory: String?
    let oldCategory: String?
    let suggestedCategory: String?
    let confidence: Decimal?
    let threshold: Decimal?
    let reason: String?

    /// The answer in a sentence.
    func words(_ names: PathNames, moneyIn: Bool, values: Values) -> String {
        func label(_ value: String?) -> String { names.category(value, moneyIn: moneyIn) }
        func percent(_ share: Decimal?) -> String? {
            share.map(values.percent(ofOne:))
        }
        let sure = percent(confidence).map { " (\($0) sure)" } ?? ""
        return switch outcome {
        case "changed": "AI chose \(label(newCategory))\(sure). It was \(label(oldCategory))."
        case "unchanged": "AI agrees with \(label(category))\(sure). Nothing changed."
        case "transfer": "AI identified a possible transfer. Category unchanged."
        case "below_confidence":
            "AI suggested \(label(suggestedCategory)) but was \(percent(confidence) ?? "not") sure"
                + (percent(threshold).map { " and needs \($0)" } ?? "") + ". Nothing changed."
        case "no_answer": "AI gave no usable answer. Nothing changed."
        case "refused":
            "AI suggested \(label(suggestedCategory)), which this transaction cannot take: "
                + "\(reason ?? "it was refused"). Nothing changed."
        case "skipped":
            "Not sent to the AI: \(reason ?? "it does not apply to this transaction")."
        default: "Not asked: \(reason ?? "the provider failed")."
        }
    }

    enum CodingKeys: String, CodingKey {
        case outcome, category, confidence, threshold, reason
        case newCategory = "new_category"
        case oldCategory = "old_category"
        case suggestedCategory = "suggested_category"
    }
}

struct ModelAnswers: Decodable, Sendable { let results: [ModelAnswer] }
