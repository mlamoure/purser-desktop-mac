import Foundation

#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

/// The system's word that the device or the app was asleep and is back: a socket that was open
/// before may be dead since.
struct WakeNotice: @unchecked Sendable {
    // Unchecked for the center alone, which every thread may use.
    let center: NotificationCenter
    let name: Notification.Name

    /// On a Mac, that it woke up. On an iPhone or iPad, where the system suspends the app itself,
    /// that the app is coming back to the foreground.
    static var system: WakeNotice {
        #if os(macOS)
            WakeNotice(
                center: NSWorkspace.shared.notificationCenter,
                name: NSWorkspace.didWakeNotification)
        #else
            WakeNotice(center: .default, name: UIApplication.willEnterForegroundNotification)
        #endif
    }

    func notices() -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { found in
            let watching = Watching(
                token: center.addObserver(forName: name, object: nil, queue: nil) { _ in
                    found.yield()
                })
            found.onTermination = { _ in center.removeObserver(watching.token) }
        }
    }

    private struct Watching: @unchecked Sendable {
        let token: any NSObjectProtocol
    }
}
