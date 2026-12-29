import AppKit

/// One tab of the gallery: a kit piece shown alone, in each of its states.
@MainActor
struct Gallery {
    let title: String
    let make: () -> NSViewController
}

let galleries: [Gallery] = [
    // Register a gallery here, one line each:
    Gallery(title: "Table") { TableGallery() },
    Gallery(title: "Forms") { FormsGallery() },
    Gallery(title: "Charts") { ChartsGallery() },
]

@MainActor
final class GalleryDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let tabs = NSTabViewController()
        for gallery in galleries {
            let item = NSTabViewItem(viewController: gallery.make())
            item.label = gallery.title
            tabs.addTabViewItem(item)
        }
        let window = NSWindow(contentViewController: tabs)
        window.title = "Purser Gallery"
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 1100, height: 760))
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

let delegate = GalleryDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
