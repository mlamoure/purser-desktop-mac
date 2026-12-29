import Foundation
import Testing

@testable import PurserKit

@Suite struct AppVersionTests {
    @Test func readsTheVersionFromABundle() throws {
        let bundle = try makeBundle(info: ["CFBundleShortVersionString": "2026.12.9"])
        #expect(AppVersion.version(in: bundle) == "2026.12.9")
    }

    @Test func aBundleWithoutAVersionHasNone() throws {
        let bundle = try makeBundle(info: ["CFBundleName": "Example"])
        #expect(AppVersion.version(in: bundle) == nil)
    }

    private func makeBundle(info: [String: String]) throws -> Bundle {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "AppVersionTests-\(UUID().uuidString).bundle")
        let contents = folder.appending(path: "Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let plist = try PropertyListSerialization.data(
            fromPropertyList: info, format: .xml, options: 0)
        try plist.write(to: contents.appending(path: "Info.plist"))
        let bundle = try #require(Bundle(url: folder))
        // Read once while the file exists: a bundle loads its Info.plist on first use.
        _ = bundle.infoDictionary
        return bundle
    }
}
