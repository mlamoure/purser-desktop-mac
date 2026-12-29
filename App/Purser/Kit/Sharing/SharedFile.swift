import AppKit
import PurserKit

/// Files that are made to be shared. Each is in a folder of its own in the app's temporary folder,
/// and gone when sharing ends; what a crash left goes at the next start.
enum SharedFile {
    static let folder = FileManager.default.temporaryDirectory.appending(path: "Shared Rows")

    /// A place for a file with this name, whatever else is shared at the time.
    static func place(_ name: String) throws -> URL {
        let own = folder.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(
            at: own, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return own.appending(path: name)
    }

    static func remove(_ file: URL) {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    /// When the app starts and when it quits.
    static func removeAll() { try? FileManager.default.removeItem(at: folder) }
}

/// The system's choices for one file, from the moment they open until the chosen service is done.
@MainActor final class SharePicker: NSObject {
    /// Those that are open or at work. A service can take longer than the window is there.
    private static var open: Set<SharePicker> = []

    let file: URL
    private let picker: NSSharingServicePicker

    init(_ file: URL) {
        self.file = file
        picker = NSSharingServicePicker(items: [file])
        super.init()
        picker.delegate = self
        Self.open.insert(self)
    }

    func show(_ request: ShareRequest) {
        guard let table = request.table, table.window != nil else { return end() }
        picker.show(relativeTo: request.place, of: table, preferredEdge: .maxY)
    }

    fileprivate func end() {
        SharedFile.remove(file)
        Self.open.remove(self)
    }
}

extension SharePicker: @MainActor NSSharingServicePickerDelegate,
    @MainActor NSSharingServiceDelegate
{
    func sharingServicePicker(
        _ picker: NSSharingServicePicker, delegateFor service: NSSharingService
    ) -> (any NSSharingServiceDelegate)? { self }

    /// Nil when the person chose none.
    func sharingServicePicker(
        _ picker: NSSharingServicePicker, didChoose service: NSSharingService?
    ) {
        if service == nil { end() }
    }

    func sharingService(_ service: NSSharingService, didShareItems items: [Any]) { end() }

    /// Also when the person cancels in the service's own sheet.
    func sharingService(
        _ service: NSSharingService, didFailToShareItems items: [Any], error: any Error
    ) { end() }
}

extension ReportDesk {
    /// Writes the rows as a file and lets the person choose what takes it.
    func share(_ request: ShareRequest, values: @escaping () -> Values, in window: NSWindow) {
        let offer = request.offer
        start(in: window, failed: "Could not share \(offer.name).") { [weak self] in
            guard let self else { return }
            line.begin("Reading \(offer.counted)…")
            let file = try SharedFile.place(offer.fileName)
            do {
                try await offer.write(to: file, progress: progress(offer.counted, values()))
                try Task.checkCancellation()
            } catch {
                SharedFile.remove(file)
                throw error
            }
            line.end()
            showChoices(file, request)
        }
    }
}
