import AppKit

/// What VoiceOver finds in a view that is never on the screen.
@MainActor struct Spoken {
    let role: String
    let label: String

    /// SwiftUI tells what a view holds only once something like VoiceOver asked for it.
    static func start() {
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        guard NSApplication.shared.responds(to: set) else { return }
        NSApplication.shared.perform(set, with: true, with: "AXEnhancedUserInterface")
    }

    /// Every element with a name in a view.
    static func all(in view: NSView?) -> [Spoken] {
        func found(_ element: Any?, _ depth: Int) -> [Spoken] {
            guard depth < 40, let element = element as? NSObject else { return [] }
            let children = ask(element, "accessibilityChildren") as? [Any] ?? []
            let own = (ask(element, "accessibilityLabel") as? String).map {
                Spoken(role: ask(element, "accessibilityRole") as? String ?? "", label: $0)
            }
            return [own].compactMap(\.self) + children.flatMap { found($0, depth + 1) }
        }
        return found(view, 0)
    }

    private static func ask(_ element: NSObject, _ name: String) -> Any? {
        let selector = NSSelectorFromString(name)
        guard element.responds(to: selector) else { return nil }
        return element.perform(selector)?.takeUnretainedValue()
    }

    /// Where the words stand on the screen, or where they would in a window that is not on it. The
    /// words of a button are its label.
    static func frame(of words: String, in view: NSView?) -> NSRect? {
        func found(_ element: Any?, _ depth: Int) -> NSRect? {
            guard depth < 40, let element = element as? NSObject else { return nil }
            if ask(element, "accessibilityValue") as? String == words
                || ask(element, "accessibilityRole") as? String == "AXButton"
                    && ask(element, "accessibilityLabel") as? String == words
            {
                return (element as? any NSAccessibilityElementProtocol)?.accessibilityFrame()
            }
            let children = ask(element, "accessibilityChildren") as? [Any] ?? []
            return children.lazy.compactMap { found($0, depth + 1) }.first
        }
        return found(view, 0)
    }

    /// The words that stand in a view by themselves.
    static func texts(in view: NSView?) -> [String] {
        func found(_ element: Any?, _ depth: Int) -> [String] {
            guard depth < 40, let element = element as? NSObject else { return [] }
            let children = ask(element, "accessibilityChildren") as? [Any] ?? []
            let own = ask(element, "accessibilityValue") as? String
            return [own].compactMap(\.self) + children.flatMap { found($0, depth + 1) }
        }
        return found(view, 0)
    }

    /// Presses the button with this name, as VoiceOver does: one that looks like a link is a link
    /// to it. False when there is none.
    static func press(_ label: String, in view: NSView?) -> Bool {
        let press = NSSelectorFromString("accessibilityPerformPress")
        func found(_ element: Any?, _ depth: Int) -> Bool {
            guard depth < 40, let element = element as? NSObject else { return false }
            if ask(element, "accessibilityLabel") as? String == label,
                ["AXButton", "AXLink"].contains(ask(element, "accessibilityRole") as? String),
                element.responds(to: press)
            {
                _ = element.perform(press)
                return true
            }
            let children = ask(element, "accessibilityChildren") as? [Any] ?? []
            return children.contains { found($0, depth + 1) }
        }
        return found(view, 0)
    }

    /// "Days, Days": the name of the control's title and the one it was given.
    var isSaidTwice: Bool {
        let parts = label.components(separatedBy: ", ")
        return parts.count.isMultiple(of: 2)
            && parts.prefix(parts.count / 2) == parts.suffix(parts.count / 2)
    }
}
