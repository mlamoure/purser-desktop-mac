import Foundation
import Testing

@testable import PurserKit

#if os(macOS)
    import AppKit
#endif

@Suite struct WakeNoticeTests {
    private let name = Notification.Name("WakeNoticeTests")

    @Test func everyNoticeIsPassedOn() async {
        let center = NotificationCenter()
        var notices = WakeNotice(center: center, name: name).notices().makeAsyncIterator()
        for _ in 0..<2 {
            center.post(name: name, object: nil)
            #expect(await notices.next() != nil)
        }
    }

    @Test func anotherNotificationIsNot() async {
        let center = NotificationCenter()
        let notices = WakeNotice(center: center, name: name).notices()
        center.post(name: Notification.Name("Another"), object: nil)
        let first = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await _ in notices { return true }
                return false
            }
            group.addTask {
                try? await Task.sleep(for: .milliseconds(50))
                return false
            }
            defer { group.cancelAll() }
            return await group.next()
        }
        #expect(first == false)
    }

    #if os(macOS)
        /// A Mac says it on the workspace's own center; the default one stays silent.
        @Test func aMacListensToTheWorkspace() async {
            let system = WakeNotice.system
            #expect(system.center === NSWorkspace.shared.notificationCenter)
            #expect(system.name == NSWorkspace.didWakeNotification)
            var notices = system.notices().makeAsyncIterator()
            system.center.post(name: NSWorkspace.didWakeNotification, object: nil)
            #expect(await notices.next() != nil)
        }
    #endif
}
