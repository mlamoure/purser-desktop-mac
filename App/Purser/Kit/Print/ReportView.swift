import AppKit
import Synchronization

/// The view that a print operation prints: one page at a time, each in the same place. It is never
/// in a window, and has nothing to do with the table on screen.
///
/// The operation runs on a thread of its own, so that the window stays alive while thousands of
/// rows are printed. What AppKit calls there reads only the layout, which any thread may.
final class ReportView: NSView {
    nonisolated private let layout: ReportLayout
    /// The print panel's choices, which its preview follows as they are made.
    nonisolated private let choices: Mutex<ReportChoices>

    init(_ layout: ReportLayout, choices: ReportChoices) {
        self.layout = layout
        self.choices = Mutex(choices)
        // Larger than any paper: the operation draws nothing outside the view.
        super.init(frame: NSRect(x: 0, y: 0, width: 20_000, height: 20_000))
        // Paper is white, whatever the window shows.
        appearance = NSAppearance(named: .aqua)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    nonisolated func choose(_ new: ReportChoices) { choices.withLock { $0 = new } }

    nonisolated override var isFlipped: Bool { true }

    /// The operation whose thread this is: the print panel makes others for its preview. AppKit
    /// declares it for the main thread alone, though it is each thread's own (NSPrintOperation.h),
    /// so it is asked for by name.
    nonisolated private var operation: NSObject? {
        (NSPrintOperation.self as AnyObject).value(forKey: "currentOperation") as? NSObject
    }

    nonisolated private var paper: ReportLayout.Paper {
        let info = operation?.value(forKey: "printInfo") as? NSPrintInfo ?? NSPrintInfo()
        return Self.paper(info, choices.withLock { $0 })
    }

    nonisolated static func paper(
        _ info: NSPrintInfo, _ choices: ReportChoices
    ) -> ReportLayout.Paper {
        ReportLayout.Paper(
            size: CGSize(
                width: info.paperSize.width - info.leftMargin - info.rightMargin,
                height: info.paperSize.height - info.topMargin - info.bottomMargin),
            // A view that makes its own pages scales them itself.
            scale: info.scalingFactor, choices: choices)
    }

    nonisolated override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        range.pointee = NSRange(location: 1, length: layout.pages(on: paper).pages.count)
        return true
    }

    nonisolated override func rectForPage(_ page: Int) -> NSRect {
        NSRect(origin: .zero, size: paper.size)
    }

    nonisolated override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext,
            let page = operation?.value(forKey: "currentPage") as? Int
        else { return }
        layout.draw(page: page, on: paper, in: context)
    }
}
