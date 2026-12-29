import XCTest

/// The accessibility check of a screen. `capture` calls it in every ordinary run and under
/// `scripts/capture --audit`, so each page, sheet, popover and pane that has a picture is also checked.
extension PurserUITestCase {
    /// The kinds of the system's audit. It stops an audit after fifteen seconds, so each has its own.
    static let auditKinds: [(name: String, type: XCUIAccessibilityAuditType)] = [
        ("contrast", .contrast), ("description", .sufficientElementDescription),
        ("detection", .elementDetection), ("hit region", .hitRegion), ("action", .action),
        ("parent and child", .parentChild),
    ]

    /// Under `scripts/capture --audit`, after each of a screen's pictures. Names and actions are the
    /// same in light, in dark and under every display setting; what can be read is not.
    func auditCapture(_ screen: String, _ appearance: String) {
        guard suite.auditing else { return }
        let isPlain = appearance == "light" && suite.setting == nil
        checkAccessibility("\(screen)--\(appearance)", onlyContrast: !isPlain)
    }

    /// Runs the system's audit on what the app shows, and keeps what VoiceOver would read there as an
    /// attachment, "spoken--<screen>".
    func checkAccessibility(
        _ screen: String, onlyContrast: Bool = false, file: StaticString = #filePath,
        line: UInt = #line
    ) {
        var found: [String] = []
        if !onlyContrast {
            let said = keepSpoken(screen)
            found =
                said.filter(\.isUnfit).map { "not words for a person: \($0.text)" }
                + said.filter(\.isDoubled).map { "a name said twice: \($0.text)" }
        }
        // One finding must not cost the pictures and audits that follow it in the test.
        let stops = !continueAfterFailure
        continueAfterFailure = true
        defer { if stops { continueAfterFailure = false } }
        let picture = ScreenPicture()
        var scene = AuditScene(app)
        var readsLeft = 3
        for (name, kind) in onlyContrast ? Array(Self.auditKinds.prefix(1)) : Self.auditKinds {
            do {
                try app.performAccessibilityAudit(for: kind) { issue in
                    let shot = try? issue.element?.snapshot()
                    if let shot, issue.auditType == .contrast, scene?.knows(shot) == false,
                        readsLeft > 0
                    {
                        readsLeft -= 1
                        scene = AuditScene(self.app) ?? scene
                    }
                    if let reason = self.isNoFinding(shot, issue, scene, picture) {
                        XCTContext.runActivity(named: "passed over: \(reason)") { _ in }
                        return true
                    }
                    found.append(
                        "\(name): \(issue.compactDescription) \(Self.words(for: shot))")
                    return true
                }
            } catch {
                found.append("\(name): the audit did not end: \(error.localizedDescription)")
            }
        }
        guard !found.isEmpty else { return }
        keep(found.joined(separator: "\n"), as: "audit--\(screen)")
        XCTFail(
            "\(screen): \(found.count) findings\n" + found.prefix(12).joined(separator: "\n"),
            file: file, line: line)
    }

    /// Why a finding of the audit is none, or nil.
    private func isNoFinding(
        _ shot: (any XCUIElementSnapshot)?, _ issue: XCUIAccessibilityAuditIssue,
        _ scene: AuditScene?, _ picture: ScreenPicture?
    ) -> String? {
        guard let shot else {
            // Its arrows say that they are the page's and not the field's. Every other element of
            // these screens names the parent it is in.
            return issue.auditType == .parentChild ? "the system's date field, or its sheet" : nil
        }
        // It has nothing to say, as the ⋯ column has nothing beside a row that is not selected.
        if shot.elementType == .cell, shot.label.isEmpty, (shot.value as? String ?? "").isEmpty,
            shot.children.isEmpty
        {
            return "an empty cell of a table"
        }
        switch issue.auditType {
        case .contrast: return isReadable(shot, issue, scene, picture)
        // The accessibility API gives these AXPress, and pressing one opens the menu.
        case .action where [.menuButton, .popUpButton].contains(shot.elementType):
            return "a menu's button, which has its action"
        case .sufficientElementDescription:
            if !shot.label.isEmpty { return "it has a name: \(shot.label)" }
            if shot.elementType == .helpTag { return "the system's tooltip under the pointer" }
            if issue.compactDescription.contains("Unknown role") {
                return "the arrows of the system's date field"
            }
            // SwiftUI's tables put each cell's views into one.
            if shot.elementType == .group, Spoken.hasWordsThroughout(shot) {
                return "a group of things that have names"
            }
            // What is in it has names.
            return scene?.isWholeLayer(shot.frame) == true
                ? "what a window, sheet or popover holds everything in" : nil
        default: return nil
        }
    }

    private func isReadable(
        _ shot: any XCUIElementSnapshot, _ issue: XCUIAccessibilityAuditIssue,
        _ scene: AuditScene?, _ picture: ScreenPicture?
    ) -> String? {
        let place = shot.frame
        if let reason = scene?.hides(shot) { return reason }
        // A control that cannot be used now is pale on purpose, as the system draws it. Words that are
        // no control say the same of themselves, and are measured.
        if !shot.isEnabled, Self.controls.contains(shot.elementType) { return "dimmed" }
        if shot.elementType == .cell, let sidebar = scene?.sidebar, place.maxX <= sidebar.maxX,
            place.maxY > sidebar.maxY || place.minY < sidebar.minY
        {
            return "partly under the sidebar's edge"
        }
        if scene?.isInSidebar(place) == true, scene?.isInBackWindow(shot) == true {
            return "the sidebar of a window without the keyboard, which the system makes pale"
        }
        if shot.elementType == .staticText, scene?.isTitle(place) == true {
            return "the window's title, which the system draws"
        }
        // The audit calls one colour "failed" in one place and "nearly passed" in another, so words are
        // measured. The system's own secondary text has 3.95:1 on white and 3.86:1 on a striped row.
        // With Increase Contrast the system makes it darker, and there small text has its 4.5:1.
        let least = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 4.5 : 3.8
        // A cell has several colours, and only the sidebar's have no elements of their own for them.
        if shot.elementType != .cell || scene?.isInSidebar(place) == true,
            let measured = picture?.contrast(in: place)
        {
            if measured >= least {
                return "measured at \(String(format: "%.2f", measured)):1"
            }
            return nil
        }
        if issue.compactDescription.contains("nearly passed"), least < 4.5 {
            return "the system's secondary text colour"
        }
        return nil
    }

    private static let controls: Set<XCUIElement.ElementType> = [
        .button, .checkBox, .radioButton, .popUpButton, .menuButton, .comboBox, .textField,
        .secureTextField, .searchField, .textView, .datePicker, .segmentedControl, .slider,
        .stepper,
        .switch, .toggle, .link, .disclosureTriangle,
    ]

    private static func words(for shot: (any XCUIElementSnapshot)?) -> String {
        guard let shot else { return "(no element)" }
        let place = "\(Int(shot.frame.minX)) \(Int(shot.frame.minY))"
        let size = "\(Int(shot.frame.width))x\(Int(shot.frame.height))"
        return "[\(shot.identifier)] \(Spoken(shot).text) at \(place) \(size)"
    }

    /// What VoiceOver would read in the front window, from its start to its end.
    @discardableResult
    func keepSpoken(_ screen: String) -> [Spoken] {
        guard let window = try? app.windows.firstMatch.snapshot() else { return [] }
        let said = Spoken.all(in: window)
        keep(said.map(\.line).joined(separator: "\n"), as: "spoken--\(screen)")
        return said
    }

    func keep(_ text: String, as name: String) {
        let kept = XCTAttachment(string: text)
        kept.name = name
        kept.lifetime = .keepAlways
        add(kept)
    }
}

/// The pixels of the screen when an audit began.
private struct ScreenPicture {
    private let pixels: [UInt8]
    private let width: Int
    private let height: Int
    private let scale: CGFloat

    init?() {
        let image = XCUIScreen.main.screenshot().image
        guard let picture = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
            let screen = NSScreen.screens.first
        else { return nil }
        width = picture.width
        height = picture.height
        scale = CGFloat(picture.width) / screen.frame.width
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard
            let context = CGContext(
                data: &pixels, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
        self.pixels = pixels
    }

    /// The contrast of the words at a place with what they stand on: the commonest pixel there
    /// against the one furthest from it, as WCAG 2 works it out.
    func contrast(in place: CGRect) -> Double? {
        let area = place.applying(CGAffineTransform(scaleX: scale, y: scale)).integral
            .intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !area.isEmpty else { return nil }
        func linear(_ part: UInt8) -> Double {
            let part = Double(part) / 255
            return part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4)
        }
        let table = (0...255).map { linear(UInt8($0)) }
        var lights: [Double] = []
        for y in Int(area.minY)..<Int(area.maxY) {
            for x in Int(area.minX)..<Int(area.maxX) {
                let at = (y * width + x) * 4
                lights.append(
                    0.2126 * table[Int(pixels[at])] + 0.7152 * table[Int(pixels[at + 1])]
                        + 0.0722 * table[Int(pixels[at + 2])])
            }
        }
        lights.sort()
        let ground = lights[lights.count / 2]
        return max(
            (lights[lights.count - 1] + 0.05) / (ground + 0.05),
            (ground + 0.05) / (lights[0] + 0.05))
    }
}

/// One stop of VoiceOver: the name, the value, the kind and the state of an element, as the system
/// gives them. It is what VoiceOver has to work with and not a recording of it.
struct Spoken {
    let text: String
    let depth: Int
    let type: XCUIElement.ElementType

    var line: String { String(repeating: "  ", count: depth) + text }

    /// A control whose title and accessibility label are the same words: VoiceOver says both.
    var isDoubled: Bool {
        [
            .checkBox, .popUpButton, .menuButton, .radioGroup, .radioButton, .button, .switch,
            .toggle,
        ]
        .contains(type) && text.firstMatch(of: #/^(.{3,}), \1(,|$)/#) != nil
    }

    /// Whether everything that an element holds can be said.
    static func hasWordsThroughout(_ shot: any XCUIElementSnapshot) -> Bool {
        !shot.children.isEmpty
            && shot.children.allSatisfy {
                !$0.label.isEmpty || !$0.title.isEmpty || !($0.value as? String ?? "").isEmpty
                    || hasWordsThroughout($0)
            }
    }

    /// A name of the code instead of words: "chevron.right", "pending_review", "NSButton".
    var isUnfit: Bool {
        // A person's address, a server's and a path in the ledger are theirs. What the setup asks for by
        // its name is typed as it stands, and so are the events that a webhook or an agent is sent.
        text.replacing(
            #/\S+@\S+|\S+:\/\/\S+|\S+:\d+\b|\bsetup_code\b|\bdocker-compose(\.override)?\.yml\b|\be\.g\.|\.home\.arpa\b|\bhooks\.token\b|\bllms\.txt\b|\b(account|agent_request|asset|award|balance|bill|budget|feed|holding|holdings|import|loan|match|price|schedule|sync|transaction)\.[a-z_]+\b|\b(assets|liabilities|equity|income|expenses)\.[a-z_.]+/#,
            with: ""
        )
        .range(
            of:
                #"\b[a-z]+(\.[a-z]+){1,}\b(?<!\.com|\.net|\.test|\.py|\.csv)|\b[a-z]+_[a-z_]+\b|\bNS[A-Z]"#,
            options: .regularExpression) != nil
    }

    init(_ element: any XCUIElementSnapshot, depth: Int = 0) {
        self.depth = depth
        type = element.elementType
        let value: String =
            switch element.value {
            case let words as String: words
            case let number as NSNumber:
                switch element.elementType {
                case .checkBox, .switch, .toggle: number == 0 ? "off" : "on"
                case .radioButton, .tab: number == 0 ? "" : "chosen"
                case .disclosureTriangle: number == 0 ? "closed" : "open"
                default: number.stringValue
                }
            case let other?: "\(other)"
            case nil: ""
            }
        var parts = [element.label.isEmpty ? element.title : element.label]
        if value != parts[0] { parts.append(value) }
        if parts.allSatisfy(\.isEmpty), let prompt = element.placeholderValue {
            parts.append("prompt: \(prompt)")
        }
        parts.append(Self.names[element.elementType] ?? "")
        if element.isSelected { parts.append("selected") }
        if !element.isEnabled { parts.append("dimmed") }
        text = parts.filter { !$0.isEmpty }.map { $0.replacingOccurrences(of: "\n", with: " ") }
            .joined(separator: ", ")
    }

    /// The elements of a window in the order VoiceOver goes. A long list has its first rows only.
    static func all(in window: any XCUIElementSnapshot) -> [Spoken] {
        var said: [Spoken] = []
        func add(_ element: any XCUIElementSnapshot, _ depth: Int) {
            switch element.elementType {
            case .scrollBar, .valueIndicator, .touchBar, .tableColumn: return
            default: break
            }
            let one = Spoken(element, depth: depth)
            let isGroup =
                [.group, .other, .scrollView, .splitGroup, .layoutArea, .cell]
                .contains(element.elementType) && element.label.isEmpty && element.title.isEmpty
            if !isGroup { said.append(one) }
            var rows = 0
            for child in element.children {
                if [.tableRow, .outlineRow].contains(child.elementType) {
                    rows += 1
                    if rows > 30 { continue }
                }
                add(child, isGroup ? depth : depth + 1)
            }
        }
        add(window, 0)
        return said
    }

    private static let names: [XCUIElement.ElementType: String] = [
        .window: "window", .sheet: "sheet", .popover: "popover", .button: "button",
        .radioButton: "radio button", .radioGroup: "radio group", .checkBox: "checkbox",
        .disclosureTriangle: "disclosure triangle", .popUpButton: "pop-up button",
        .menuButton: "menu button", .comboBox: "combo box", .textField: "text field",
        .secureTextField: "secure text field", .searchField: "search field",
        .textView: "text area", .datePicker: "date field", .image: "image", .link: "link",
        .table: "table", .outline: "outline", .tableRow: "row", .outlineRow: "row",
        .toolbar: "toolbar", .segmentedControl: "segmented control", .switch: "switch",
        .slider: "slider", .stepper: "stepper", .progressIndicator: "progress",
        .activityIndicator: "progress", .splitter: "splitter", .group: "group", .cell: "cell",
        .tabGroup: "tab group", .tab: "tab", .colorWell: "color well", .browser: "browser",
        .toggle: "toggle", .dialog: "dialog", .helpTag: "help tag",
    ]
}
