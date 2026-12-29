import AppKit
import ObjectiveC

/// The test bundle's principal class (`NSPrincipalClass` in project.yml): XCTest makes one before it
/// runs any test.
@objc(OffScreenBundle) final class OffScreenBundle: NSObject {
    override init() {
        super.init()
        MainActor.assumeIsolated { OffScreen.install() }
    }
}

/// Keeps everything the tests make off the desktop of the person whose Mac runs them: no window,
/// sheet, popover, alert or menu comes onto a screen, takes the keyboard or activates the process.
/// Sheets are kept, so that a test finds the ones its windows have. `scripts/check` watches that it
/// holds. The UI tests see the real thing, in a virtual machine.
@MainActor enum OffScreen {
    private struct Open {
        weak var parent: NSWindow?
        let sheet: NSWindow
        let done: ((NSApplication.ModalResponse) -> Void)?
    }

    private typealias Order = @convention(c) (NSWindow, Selector, Int, Int) -> Void

    private static var open: [Open] = []
    private static var realOrder: Order?
    private(set) static var isInstalled = false

    static func install() {
        guard !isInstalled else { return }
        isInstalled = true
        windows()
        sheets()
        let nothing: @convention(block) (AnyObject) -> Void = { _ in }
        let none: @convention(block) (AnyObject, AnyObject?) -> Void = { _, _ in }
        let flag: @convention(block) (AnyObject, Bool) -> Void = { _, _ in }
        let isDone: @convention(block) (AnyObject, Int) -> Bool = { _, _ in true }
        let isAborted: @convention(block) (AnyObject, AnyObject?) -> Int = { _, _ in
            NSApplication.ModalResponse.abort.rawValue
        }
        let isNoRequest: @convention(block) (AnyObject, Int) -> Int = { _, _ in 0 }
        replace(NSApplication.self, "activate", nothing)
        replace(NSApplication.self, "activateIgnoringOtherApps:", flag)
        replace(NSApplication.self, "setActivationPolicy:", isDone)
        replace(NSApplication.self, "requestUserAttention:", isNoRequest)
        // An alert's `runModal` comes here too. Nobody is there to answer it.
        replace(NSApplication.self, "runModalForWindow:", isAborted)

        let popover: @convention(block) (AnyObject, NSRect, AnyObject?, Int) -> Void = {
            _, _, _, _ in
        }
        replace(NSPopover.self, "showRelativeToRect:ofView:preferredEdge:", popover)
        replace(NSPopover.self, "showRelativeToToolbarItem:", none)

        let menu: @convention(block) (AnyObject, AnyObject?, NSPoint, AnyObject?) -> Bool = {
            _, _, _, _ in false
        }
        let context: @convention(block) (AnyObject, AnyObject?, AnyObject?, AnyObject?) -> Void = {
            _, _, _, _ in
        }
        replace(NSMenu.self, "popUpMenuPositioningItem:atLocation:inView:", menu)
        replace(object_getClass(NSMenu.self)!, "popUpContextMenu:withEvent:forView:", context)
    }

    /// Orders a window in for real: for the test that `scripts/check` sees it.
    static func reallyShow(_ window: NSWindow) {
        realOrder?(
            window, #selector(NSWindow.order(_:relativeTo:)),
            NSWindow.OrderingMode.above.rawValue, 0)
    }

    private static func windows() {
        let nothing: @convention(block) (AnyObject) -> Void = { _ in }
        for name in ["orderFrontRegardless", "makeKeyWindow", "makeMainWindow"] {
            replace(NSWindow.self, name, nothing)
        }
        let none: @convention(block) (AnyObject, AnyObject?) -> Void = { _, _ in }
        for name in [
            "orderFront:", "orderBack:", "makeKeyAndOrderFront:", "miniaturize:",
            "toggleFullScreen:",
        ] { replace(NSWindow.self, name, none) }
        let visible: @convention(block) (AnyObject, Bool) -> Void = { _, _ in }
        replace(NSWindow.self, "setIsVisible:", visible)

        let selector = #selector(NSWindow.order(_:relativeTo:))
        for type in types(NSWindow.self, with: selector) {
            guard let method = class_getInstanceMethod(type, selector) else { continue }
            let real = unsafeBitCast(method_getImplementation(method), to: Order.self)
            if type == NSWindow.self { realOrder = real }
            // Only the way out is open.
            let block: @convention(block) (NSWindow, Int, Int) -> Void = { window, place, other in
                if place == NSWindow.OrderingMode.out.rawValue {
                    real(window, selector, place, other)
                }
            }
            method_setImplementation(method, imp_implementationWithBlock(block))
        }
    }

    private static func sheets() {
        let begin:
            @convention(block) (
                NSWindow, NSWindow, ((NSApplication.ModalResponse) -> Void)?
            ) -> Void = { open.append(Open(parent: $0, sheet: $1, done: $2)) }
        replace(NSWindow.self, "beginSheet:completionHandler:", begin)
        replace(NSWindow.self, "beginCriticalSheet:completionHandler:", begin)
        let answer: @convention(block) (NSWindow, NSWindow, Int) -> Void = {
            end($1, .init(rawValue: $2))
        }
        replace(NSWindow.self, "endSheet:returnCode:", answer)
        let close: @convention(block) (NSWindow, NSWindow) -> Void = { end($1, .stop) }
        replace(NSWindow.self, "endSheet:", close)
        let attached: @convention(block) (NSWindow) -> NSWindow? = { window in
            open.first { $0.parent === window }?.sheet
        }
        replace(NSWindow.self, "attachedSheet", attached)
        let all: @convention(block) (NSWindow) -> NSArray = { window in
            open.filter { $0.parent === window }.map(\.sheet) as NSArray
        }
        replace(NSWindow.self, "sheets", all)
        let parent: @convention(block) (NSWindow) -> NSWindow? = { window in
            open.first { $0.sheet === window }?.parent
        }
        replace(NSWindow.self, "sheetParent", parent)
    }

    private static func end(_ sheet: NSWindow, _ response: NSApplication.ModalResponse) {
        guard let place = open.firstIndex(where: { $0.sheet === sheet }) else { return }
        open.remove(at: place).done?(response)
    }

    /// The class and those of its subclasses that have a method of their own for `selector`: AppKit
    /// and SwiftUI have windows that order themselves in.
    private static func types(_ base: AnyClass, with selector: Selector) -> [AnyClass] {
        var count: UInt32 = 0
        guard let list = objc_copyClassList(&count) else { return [base] }
        defer { free(UnsafeMutableRawPointer(list)) }
        // Bare pointers: some of the runtime's classes are no objects, and Swift's own way to read
        // the list casts each, which traps.
        let pointers = UnsafeRawPointer(list).assumingMemoryBound(to: UnsafeRawPointer.self)
        let wanted = unsafeBitCast(base, to: UnsafeRawPointer.self)
        var found: [AnyClass] = [base]
        for index in 0..<Int(count) where pointers[index] != wanted {
            let type: AnyClass = unsafeBitCast(pointers[index], to: AnyClass.self)
            var parent: AnyClass? = class_getSuperclass(type)
            while let some = parent, unsafeBitCast(some, to: UnsafeRawPointer.self) != wanted {
                parent = class_getSuperclass(some)
            }
            guard parent != nil, let above = class_getSuperclass(type) else { continue }
            if class_getInstanceMethod(type, selector) != class_getInstanceMethod(above, selector) {
                found.append(type)
            }
        }
        return found
    }

    private static func replace(_ base: AnyClass, _ name: String, _ block: Any) {
        let selector = NSSelectorFromString(name)
        guard class_getInstanceMethod(base, selector) != nil else {
            preconditionFailure("\(base) has no \(name)")
        }
        for type in types(base, with: selector) {
            guard let method = class_getInstanceMethod(type, selector) else { continue }
            method_setImplementation(method, imp_implementationWithBlock(block))
        }
    }
}
