import Foundation
import Testing

@testable import PurserKit

/// Every fixed list of codes in the server's `openapi.json` is one of three things: shown, and
/// then every code of it has words; part of a sentence a page writes; or never shown. A new list,
/// or a new code in one, fails here until someone says which.
@Suite struct ChoiceTests {
    @Test func everyCodeAPageShowsHasWords() throws {
        for (codes, places) in try enumerations() {
            guard let kind = Self.shown[codes] else { continue }
            let known = Set(kind.words.map(\.code))
            for code in codes.split(separator: " ").map(String.init) {
                #expect(known.contains(code), "\(kind) has no words for \(code) (\(places[0]))")
            }
        }
    }

    @Test func everyListIsAccountedFor() throws {
        let found = try enumerations()
        for (codes, places) in found where Self.shown[codes] == nil {
            #expect(
                Self.inSentences.contains(codes) || Self.notShown.contains(codes),
                "\"\(codes)\" at \(places.joined(separator: ", "))")
        }
        let listed = Set(Self.shown.keys).union(Self.inSentences).union(Self.notShown)
        #expect(listed.subtracting(found.keys).isEmpty)
    }

    @Test func noCodeIsListedTwice() {
        for kind in ChoiceKind.allCases {
            let codes = kind.words.map(\.code)
            #expect(!codes.isEmpty && Set(codes).count == codes.count, "\(kind)")
        }
    }

    @Test func words() {
        let values = values()
        #expect(values.choice(.accountType, "credit_card") == "Credit card")
        #expect(values.choice(.lotSelection, "fifo") == "First in, first out")
        #expect(values.choice(.lotMethod, "fifo") == "First in")
        #expect(values.choice(.lotMethod, "spec_id") == "Spec id")
        #expect(values.choice(.lotMethod, nil) == "—")
        #expect(values.choice(.lotMethod, "") == "—")
        #expect(Values.plainWords("when_certain") == "When certain")
        #expect(Values.plainWords("") == "")
        #expect(values.reason("no_basis") == "no cost basis")
        #expect(values.reason("added_later") == "not known")
        #expect(values.reason(nil) == "not known")
    }

    @Test func accountGroups() {
        #expect(AccountGroup.of("savings").name == "Banking")
        #expect(AccountGroup.of("added_later") == .other)
        let types = Set(AccountGroup.all.flatMap(\.types))
        #expect(types.isSubset(of: ChoiceKind.accountType.words.map(\.code)))
    }

    /// The codes of each list, sorted, and where it stands. A list of one code names a shape and
    /// is no choice.
    private func enumerations() throws -> [String: [String]] {
        let file = ServerSchema.repository.appending(path: "api/openapi.json")
        let document = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: file))
        var found: [String: [String]] = [:]
        func walk(_ value: JSONValue, _ path: [String]) {
            switch value {
            case .object(let members):
                if case .array(let codes)? = members["enum"], codes.count > 1 {
                    let names = codes.compactMap { code in
                        if case .string(let name) = code { name } else { nil }
                    }
                    found[names.sorted().joined(separator: " "), default: []]
                        .append(path.joined(separator: "/"))
                }
                for (key, member) in members.sorted(by: { $0.key < $1.key }) {
                    walk(member, path + [key])
                }
            case .array(let items):
                for (place, item) in items.enumerated() { walk(item, path + ["\(place)"]) }
            default: break
            }
        }
        walk(document, [])
        return found
    }
}
