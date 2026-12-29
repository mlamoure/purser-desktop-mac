import AppKit
import UniformTypeIdentifiers

/// Dragged rows: a CSV file for the Finder, the same rows as text for an app that takes text.
final class TableDrag: NSFilePromiseProvider {
    /// Marks the other rows of a drag, which carry nothing.
    static let companion = NSPasteboard.PasteboardType("io.github.mlamoure.Purser.dragged-row")

    let writer: Writer
    /// Nil while a row is still to be read: a part of what was dragged would pass for all.
    private let text: String?

    /// `failed` is told why no file was written.
    @MainActor init(
        _ offer: RowsOffer, text: String?,
        failed: @escaping @MainActor @Sendable (any Error) -> Void = { _ in }
    ) {
        writer = Writer(offer, failed: failed)
        self.text = text
        super.init()
        fileType = UTType.commaSeparatedText.identifier
        delegate = writer
    }

    override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        super.writableTypes(for: pasteboard) + (text == nil ? [] : [.string, .tabularText])
    }

    override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        type == .string || type == .tabularText ? text : super.pasteboardPropertyList(forType: type)
    }

    override func writingOptions(
        forType type: NSPasteboard.PasteboardType, pasteboard: NSPasteboard
    ) -> NSPasteboard.WritingOptions {
        type == .string || type == .tabularText
            ? [] : super.writingOptions(forType: type, pasteboard: pasteboard)
    }

    /// Writes the file where it was dropped, away from the main thread.
    final class Writer: NSObject, NSFilePromiseProviderDelegate {
        let fileName: String
        private let offer: RowsOffer
        private let failed: @MainActor @Sendable (any Error) -> Void
        private let queue = OperationQueue()

        /// The system's closure, which any thread may call.
        private struct Done: @unchecked Sendable {
            let call: ((any Error)?) -> Void
        }

        @MainActor init(
            _ offer: RowsOffer, failed: @escaping @MainActor @Sendable (any Error) -> Void
        ) {
            fileName = offer.fileName
            self.offer = offer
            self.failed = failed
        }

        func filePromiseProvider(
            _ provider: NSFilePromiseProvider, fileNameForType fileType: String
        ) -> String { fileName }

        func filePromiseProvider(
            _ provider: NSFilePromiseProvider, writePromiseTo url: URL,
            completionHandler: @escaping ((any Error)?) -> Void
        ) {
            let done = Done(call: completionHandler)
            Task { [offer, failed] in
                do {
                    try await offer.write(to: url)
                    done.call(nil)
                } catch {
                    done.call(error)
                    await failed(error)
                }
            }
        }

        func operationQueue(for provider: NSFilePromiseProvider) -> OperationQueue { queue }
    }
}
