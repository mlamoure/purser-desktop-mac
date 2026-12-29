import AppKit

/// Drives a table of 50,000 rows as a person would and writes what each step took to the file
/// `GALLERY_BENCH` names. Run by `bench.py` in a test machine, on a Release build.
///
/// A frame's work is everything the main thread does for one step: moving the rows, making and
/// laying out cells, drawing them and handing them to the system. The interval between frames
/// shows what reached the screen.
@MainActor
final class TableBenchmark: NSViewController {
    nonisolated static let rows = 50_000
    private static let fling = 600
    /// More of them for a profile, which needs seconds of one step.
    private static let jumps =
        ProcessInfo.processInfo.environment["GALLERY_BENCH_JUMPS"].flatMap(Int.init) ?? 180
    private static let presses = 120
    /// Left out at the start of a phase, while fonts and views are made for the first time.
    private static let warmUp = 10

    private var tables: [(String, TableController<SampleRow>, () -> Void)] = []
    private var link: CADisplayLink?
    private var step: ((CADisplayLink) -> Void)?
    private var results: [String: [String: [Double]]] = [:]

    override func loadView() { view = NSView() }

    override func viewDidAppear() {
        super.viewDidAppear()
        let flat = (0..<Self.rows).map { SampleRow($0) }
        let split = (0..<Self.rows).map { SampleRow($0, splits: true) }
        tables = [
            make("flat", outline: false) { $0.setRows(flat) },
            make("outline", outline: true) { table in
                table.setRows(split)
                // Every third row is a split; the first thousand of them are open.
                table.applying {
                    for index in stride(from: 0, to: 3_000, by: 3) {
                        table.outline?.expandItem(table.topLine(index))
                    }
                }
            },
            make("paged", outline: false) { table in
                table.onNeedRows = { [weak table] range in
                    // Answered on the next turn of the run loop, so that placeholders are drawn too.
                    Task {
                        table?.setPage(Array(flat[range]), at: range.lowerBound, total: flat.count)
                    }
                }
                table.setPage(Array(flat[0..<50]), at: 0, total: flat.count)
            },
        ]
        link = view.displayLink(target: self, selector: #selector(tick))
        link?.add(to: .main, forMode: .common)
        Task {
            // The machine settles after the window opens.
            try? await Task.sleep(for: .seconds(2))
            // One table alone, when only that one changed.
            let only = ProcessInfo.processInfo.environment["GALLERY_BENCH_TABLE"]
            for (name, table, load) in tables where only == nil || only == name {
                await run(name, table, load) {
                    if name == "outline" { self.openLongSplit(in: table, above: split) }
                }
            }
            if only == nil || only == "register" { await runRegister() }
            finish()
        }
    }

    private func make(
        _ name: String, outline: Bool, load: @escaping (TableController<SampleRow>) -> Void
    ) -> (String, TableController<SampleRow>, () -> Void) {
        let table = TableController(
            name: "bench.\(name)", columns: SampleColumns.register { _ in },
            children: outline ? { $0.lines } : nil)
        table.typeSelect = \.payee
        table.spoken = SampleColumns.spoken
        table.rowMenu = { _ in NSMenu() }
        table.onSelect = { _ in }
        return (name, table, { load(table) })
    }

    /// A transaction of 100 lines on top of the others, opened and closed.
    private func openLongSplit(in table: TableController<SampleRow>, above rows: [SampleRow]) {
        let lines = (0..<100).map { SampleRow(id: "long.\($0)", payee: "Line \($0)", cents: -100) }
        let long = SampleRow(id: "long", payee: "Long split", cents: -10_000, lines: lines)
        table.setRows([long] + rows)
        table.scrollToTop()
        let line = table.topLine(0)
        for _ in 0..<10 {
            record("outline", "open 100 lines", [timed { table.outline?.expandItem(line) }])
            record("outline", "close 100 lines", [timed { table.outline?.collapseItem(line) }])
        }
    }

    @objc private func tick(_ link: CADisplayLink) { step?(link) }

    func run<Row>(
        _ name: String, _ table: TableController<Row>, _ load: () -> Void,
        more: () async -> Void = {}
    ) async {
        addChild(table)
        table.view.frame = view.bounds
        table.view.autoresizingMask = [.width, .height]
        view.addSubview(table.view)
        view.window?.makeFirstResponder(table.table)
        record(name, "load", [timed(load)])

        // Two and a half screens' worth of rows a second is a brisk swipe on a trackpad.
        let flung = await frames(Self.fling) { _ in
            table.scroll(toY: table.scrollView.contentView.bounds.minY + 40)
        }
        record(name, "scroll", flung.work)
        record(name, "scroll interval", flung.intervals)

        var random = SystemRandomNumberGenerator()
        let height = table.table.frame.height
        let jumped = await frames(Self.jumps) { _ in
            table.scroll(toY: CGFloat(Int.random(in: 0..<Int(height), using: &random)))
        }
        record(name, "jump", jumped.work)
        record(name, "jump interval", jumped.intervals)

        table.scroll(toY: 20_000 * table.lineHeight)
        table.table.selectRowIndexes([20_010], byExtendingSelection: false)
        let pressed = await frames(Self.presses) { _ in
            self.press(NSDownArrowFunctionKey, in: table)
        }
        record(name, "select by key", pressed.work)

        var clicked: [Double] = []
        for index in 0..<30 {
            clicked.append(
                timed {
                    table.table.selectRowIndexes([20_000 + index * 7], byExtendingSelection: false)
                })
        }
        record(name, "select a row", clicked)
        record(
            name, "select all",
            (0..<10).map { _ in
                table.table.selectRowIndexes([0], byExtendingSelection: false)
                return timed { table.table.selectAll(nil) }
            })
        table.table.selectRowIndexes([20_000], byExtendingSelection: false)
        record(name, "new rows", (0..<5).map { _ in timed(load) })
        await more()
        table.view.removeFromSuperview()
        table.removeFromParent()
    }

    private func press<Row>(_ key: Int, in table: TableController<Row>) {
        guard let window = view.window, let scalar = UnicodeScalar(key),
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: String(Character(scalar)),
                charactersIgnoringModifiers: String(Character(scalar)), isARepeat: false,
                keyCode: 125)
        else { return }
        window.sendEvent(event)
    }

    /// Milliseconds until the main thread has done everything for a change, drawing included.
    private func timed(_ change: () -> Void) -> Double {
        let start = ContinuousClock.now
        change()
        view.window?.displayIfNeeded()
        CATransaction.flush()
        return (ContinuousClock.now - start) / .milliseconds(1)
    }

    /// Runs `change` once per frame of the display.
    func frames(
        _ count: Int, _ change: @escaping (Int) -> Void
    ) async -> (work: [Double], intervals: [Double]) {
        await withCheckedContinuation { done in
            var work: [Double] = []
            var intervals: [Double] = []
            var last: CFTimeInterval?
            var index = 0
            step = { link in
                if let last, index > Self.warmUp {
                    intervals.append((link.timestamp - last) * 1000)
                }
                last = link.timestamp
                guard index < count else {
                    self.step = nil
                    return done.resume(returning: (work, intervals))
                }
                let took = self.timed { change(index) }
                if index >= Self.warmUp { work.append(took) }
                index += 1
            }
        }
    }

    func record(_ table: String, _ what: String, _ milliseconds: [Double]) {
        results[table, default: [:]][what, default: []] += milliseconds
        // How far it came, for a run that does not end.
        let path = ProcessInfo.processInfo.environment["GALLERY_BENCH"] ?? ""
        try? Data("\(table) \(what)".utf8).write(to: URL(filePath: path + ".step"))
    }

    private func finish() {
        link?.invalidate()
        let path = ProcessInfo.processInfo.environment["GALLERY_BENCH"] ?? ""
        do {
            let answer: [String: Any] = [
                "results": results, "refresh": view.window?.screen?.maximumFramesPerSecond ?? 0,
                "rows": Self.rows,
            ]
            try JSONSerialization.data(withJSONObject: answer).write(
                to: URL(filePath: path), options: .atomic)
        } catch {
            FileHandle.standardError.write(Data("benchmark: \(error)\n".utf8))
        }
        NSApp.terminate(nil)
    }
}
