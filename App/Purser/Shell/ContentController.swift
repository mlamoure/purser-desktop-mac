import AppKit
import PurserKit

/// The area beside the sidebar: the page, or why there is none.
final class ContentController: NSViewController {
    private var shown: NSViewController?
    /// How a sync that was asked for in this window goes, under whatever page it shows.
    let syncLine = SyncLine()
    /// How far a report of this window is, above the sync's line.
    let reportLine: ReportProgressLine

    /// A file that Import takes is held over the window.
    var isDropTarget = false {
        didSet {
            guard isDropTarget != oldValue else { return }
            highlight.removeFromSuperview()
            guard isDropTarget else { return }
            highlight.frame = view.bounds
            view.addSubview(highlight)
        }
    }
    private let highlight = DropHighlight()

    init(reportLine: ReportProgressLine) {
        self.reportLine = reportLine
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override func loadView() {
        view = ContentView()
        view.setAccessibilityIdentifier("content")
        highlight.autoresizingMask = [.width, .height]
        for line in [reportLine, syncLine] as [NSView] {
            line.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(line)
            NSLayoutConstraint.activate([
                line.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                line.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            ])
        }
        NSLayoutConstraint.activate([
            reportLine.bottomAnchor.constraint(equalTo: syncLine.topAnchor),
            syncLine.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    func show(_ page: NSViewController) {
        if shown === page { return }
        remove()
        shown = page
        addChild(page)
        fill(with: page.view)
    }

    /// While the stored sign-in is used, and when the server does not answer.
    func show(_ stage: AppSession.Stage, tryAgain: @escaping () -> Void) {
        remove()
        switch stage {
        case .offline(let problem):
            fill(with: MessageView(problem, button: "Try Again", action: tryAgain))
        case .connecting:
            let spinner = NSProgressIndicator()
            spinner.style = .spinning
            spinner.controlSize = .small
            spinner.setAccessibilityLabel("Connecting")
            spinner.isDisplayedWhenStopped = false
            spinner.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(spinner)
            NSLayoutConstraint.activate([
                spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            ])
            // Most servers answer before anybody has to be told to wait.
            Task { [weak spinner] in
                try? await Task.sleep(for: .milliseconds(500))
                spinner?.startAnimation(nil)
            }
        case .signedIn, .signedOut: break
        }
    }

    private func remove() {
        shown?.removeFromParent()
        shown = nil
        for view in view.subviews where view !== syncLine && view !== reportLine {
            view.removeFromSuperview()
        }
    }

    private func fill(with content: NSView) {
        content.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            content.topAnchor.constraint(equalTo: view.topAnchor),
            content.bottomAnchor.constraint(equalTo: reportLine.topAnchor),
        ])
    }
}

/// On macOS 26 the toolbar keeps the look of light after a change to dark, and the other way round,
/// over a page that was scrolled and is at its top again. The next scroll puts it right, so the page
/// is scrolled by a point and back.
private final class ContentView: NSView {
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        guard let clip = pageScroll?.contentView, clip.bounds.minY <= 0 else { return }
        // With a bar under the toolbar, a scroll puts it right only while the bar's edge is soft.
        // Nobody sees that: at the page's top nothing is behind the bar.
        softenBars(true)
        Task { [weak self] in
            defer { self?.softenBars(false) }
            // Once the system's cross-fade is over, and for long enough: sooner or shorter, the
            // toolbar does not take it up.
            try? await Task.sleep(for: .milliseconds(1_200))
            guard let clip = self?.pageScroll?.contentView, clip.bounds.minY <= 0 else { return }
            let top = clip.bounds.origin
            clip.scroll(to: NSPoint(x: top.x, y: top.y + 1))
            try? await Task.sleep(for: .milliseconds(400))
            guard clip.bounds.minY == top.y + 1 else { return }
            clip.scroll(to: top)
        }
    }

    private func softenBars(_ isSoft: Bool) {
        guard #available(macOS 26.1, *) else { return }
        let split = window?.contentViewController as? NSSplitViewController
        for bar in split?.splitViewItems.flatMap(\.topAlignedAccessoryViewControllers) ?? [] {
            bar.preferredScrollEdgeEffectStyle = isSoft ? .soft : .automatic
        }
    }

    /// The scroll view that fills the page, if it has one.
    private var pageScroll: NSScrollView? {
        var views = subviews
        while !views.isEmpty {
            if let scroll = views.lazy.compactMap({ $0 as? NSScrollView }).first(where: {
                $0.frame.width >= bounds.width && $0.frame.height >= bounds.height / 2
            }) {
                return scroll
            }
            views = views.flatMap(\.subviews)
        }
        return nil
    }
}
