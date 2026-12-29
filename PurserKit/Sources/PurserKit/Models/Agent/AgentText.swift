import Foundation

/// The part of Markdown an answer may use: paragraphs, lists, fenced code, and bold, italic and
/// code inside a line. A link shows its words and an image its description: the app never opens or
/// fetches anything an agent wrote. Everything else, HTML too, stays the text it is.
public struct AgentText: Hashable, Sendable {
    public struct Span: Hashable, Sendable {
        public var text: String
        public var isStrong = false
        public var isEmphasized = false
        public var isCode = false
    }

    public enum Block: Hashable, Sendable {
        case paragraph([Span])
        case list(isNumbered: Bool, [[Span]])
        case code(String)
    }

    public let blocks: [Block]

    public init(_ text: String) {
        var parser = BlockParser(text)
        blocks = parser.parse()
    }

    /// Without any marks, for VoiceOver and Copy.
    public var plain: String {
        blocks.map { block in
            switch block {
            case .paragraph(let spans): Self.plain(spans)
            case .list(let isNumbered, let items):
                items.enumerated().map { index, item in
                    (isNumbered ? "\(index + 1). " : "• ") + Self.plain(item)
                }.joined(separator: "\n")
            case .code(let code): code
            }
        }.joined(separator: "\n\n")
    }

    static func plain(_ spans: [Span]) -> String { spans.map(\.text).joined() }

    // MARK: Lines

    private struct BlockParser {
        private var lines: ArraySlice<String>
        private var blocks: [Block] = []
        private var paragraph: [String] = []

        init(_ text: String) {
            lines =
                text.split(omittingEmptySubsequences: false) { $0.isNewline }
                .map(String.init)[...]
        }

        mutating func parse() -> [Block] {
            while let line = lines.popFirst() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("```") {
                    endParagraph()
                    blocks.append(.code(takeCode()))
                } else if trimmed.isEmpty {
                    endParagraph()
                } else if let item = Self.item(line) {
                    endParagraph()
                    blocks.append(takeList(from: item))
                } else {
                    // A heading is not part of it: its words stay, without the marks.
                    let words = trimmed.drop { $0 == "#" }
                    paragraph.append(words.trimmingCharacters(in: .whitespaces))
                }
            }
            endParagraph()
            return blocks
        }

        private mutating func endParagraph() {
            if paragraph.isEmpty { return }
            blocks.append(.paragraph(AgentText.spans(paragraph.joined(separator: " "))))
            paragraph = []
        }

        private mutating func takeCode() -> String {
            var code: [String] = []
            while let line = lines.popFirst() {
                if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { break }
                code.append(line)
            }
            return code.joined(separator: "\n")
        }

        private mutating func takeList(from first: (isNumbered: Bool, text: String)) -> Block {
            var items = [first.text]
            while let line = lines.first {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty { break }
                if let next = Self.item(line) {
                    guard next.isNumbered == first.isNumbered else { break }
                    items.append(next.text)
                } else if line.hasPrefix("  ") {
                    items[items.count - 1] += " " + trimmed
                } else {
                    break
                }
                lines.removeFirst()
            }
            return .list(isNumbered: first.isNumbered, items.map(AgentText.spans))
        }

        private static func item(_ line: String) -> (isNumbered: Bool, text: String)? {
            let line = line.drop { $0 == " " || $0 == "\t" }
            for mark in ["- ", "* ", "+ "] where line.hasPrefix(mark) {
                return (false, String(line.dropFirst(2)))
            }
            let digits = line.prefix { $0.isASCII && $0.isNumber }
            guard (1...9).contains(digits.count) else { return nil }
            let rest = line.dropFirst(digits.count)
            guard rest.hasPrefix(". ") || rest.hasPrefix(") ") else { return nil }
            return (true, String(rest.dropFirst(2)))
        }
    }

    // MARK: Inside a line

    static func spans(_ text: String) -> [Span] {
        let characters = Array(text)
        var spans: [Span] = []
        var current = Span(text: "")
        var index = 0

        func place(of mark: Character, from start: Int) -> Int? {
            start < characters.count ? characters[start...].firstIndex(of: mark) : nil
        }
        func next(_ offset: Int) -> Character? {
            index + offset < characters.count ? characters[index + offset] : nil
        }
        func end() {
            if !current.text.isEmpty { spans.append(current) }
            current.text = ""
        }

        while index < characters.count {
            let character = characters[index]
            if character == "\\", let escaped = next(1), escaped.isASCII,
                escaped.isPunctuation || escaped.isSymbol
            {
                current.text.append(escaped)
                index += 2
                continue
            }
            if character == "`", let close = place(of: "`", from: index + 1) {
                end()
                var code = current
                code.text = String(characters[(index + 1)..<close])
                code.isCode = true
                if !code.text.isEmpty { spans.append(code) }
                index = close + 1
                continue
            }
            if character == "*" || character == "_" {
                if next(1) == character {
                    let closes = zip(
                        characters.dropFirst(index + 2), characters.dropFirst(index + 3)
                    )
                    .contains { $0 == character && $1 == character }
                    if current.isStrong || closes {
                        end()
                        current.isStrong.toggle()
                        index += 2
                        continue
                    }
                } else {
                    // `account_id` is a word, not the start of italics.
                    let isInWord =
                        character == "_" && index > 0
                        && (characters[index - 1].isLetter || characters[index - 1].isNumber)
                    let closes = place(of: character, from: index + 1) != nil
                    if current.isEmphasized || (closes && !isInWord) {
                        end()
                        current.isEmphasized.toggle()
                        index += 1
                        continue
                    }
                }
            }
            let isImage = character == "!" && next(1) == "["
            if character == "[" || isImage {
                let open = isImage ? index + 1 : index
                if let close = place(of: "]", from: open + 1), close + 1 < characters.count,
                    characters[close + 1] == "(", let last = place(of: ")", from: close + 2)
                {
                    current.text += plain(Self.spans(String(characters[(open + 1)..<close])))
                    index = last + 1
                    continue
                }
            }
            current.text.append(character)
            index += 1
        }
        end()
        return spans
    }
}
