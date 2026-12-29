import Foundation
import Testing

/// What the app logs may leave this Mac in a report, so it holds nothing of the person's. The
/// package reviews its own lines; the app has none that says a text is public.
@Suite struct PublicLogTests {
    @Test func noLineOfTheAppIsPublic() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../..").standardized
        let files = try #require(
            FileManager.default.enumerator(
                at: root.appending(path: "App"), includingPropertiesForKeys: nil))
        var count = 0
        for case let file as URL in files where file.pathExtension == "swift" {
            count += 1
            let text = try String(contentsOf: file, encoding: .utf8)  // local file
            #expect(!text.contains("privacy: .public"), "\(file.lastPathComponent)")
        }
        #expect(count > 100)
    }
}
