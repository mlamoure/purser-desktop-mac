import Foundation
import Testing

/// The package's own source files, for tests of what the code may say.
enum SourceFiles {
    static func all() throws -> [URL] {
        let folder = ServerSchema.repository.appending(path: "Sources/PurserKit")
        let files = try #require(
            FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
        let found = files.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        try #require(found.count > 100)
        return found
    }
}

@Suite struct SourceRulesTests {
    /// Undo is about typing only, until the server has an undo of its own: no change that a model
    /// saves leaves a step for it.
    @Test func noModelOffersAnUndoStep() throws {
        let step = try Regex(#"UndoableWrite\s*(\.init\s*)?\(|registerUndo|setActionName"#)
        for file in try SourceFiles.all() {
            let text = try String(contentsOf: file, encoding: .utf8)  // local file
            #expect(!text.contains(step), "\(file.lastPathComponent) offers an undo step")
        }
    }
}
