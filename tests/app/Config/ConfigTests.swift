import Foundation
import Testing

/// The promises the bundle makes to the system, read from the files the app is built with.
@Suite struct ConfigTests {
    @Test func theSandboxAllowsOnlyWhatTheAppNeeds() throws {
        let entitlements = try plist("App/Config/Purser.entitlements")
        #expect(
            Set(entitlements.keys) == [
                "com.apple.security.app-sandbox",
                "com.apple.security.files.user-selected.read-write",
                "com.apple.security.network.client",
                "com.apple.security.network.server",
                "com.apple.security.print",
            ])
        #expect(entitlements.values.allSatisfy { $0 as? Bool == true })
    }

    @Test func connectionLinksOpenTheApp() throws {
        let types = try plist("App/Config/Info.plist")["CFBundleURLTypes"] as? [[String: Any]]
        let schemes = types?.compactMap { $0["CFBundleURLSchemes"] as? [String] }.flatMap(\.self)
        #expect(schemes == ["purser"])
    }

    /// What Import takes by its name, as one of the apps that can open it and never the usual one.
    @Test func theDockIconTakesFilesToImport() throws {
        let types = try plist("App/Config/Info.plist")["CFBundleDocumentTypes"] as? [[String: Any]]
        let found = try #require(types)
        let names = found.compactMap { $0["CFBundleTypeExtensions"] as? [String] }.flatMap(\.self)
        #expect(Set(names) == ["csv", "qif", "quicken"])
        #expect(found.allSatisfy { $0["LSHandlerRank"] as? String == "Alternate" })
    }

    @Test func theLocalNetworkRequestIsExplained() throws {
        let reason = try plist("App/Config/Info.plist")["NSLocalNetworkUsageDescription"] as? String
        #expect(reason?.isEmpty == false)
    }

    /// The app checks certificates and refuses plain HTTP itself (DESIGN.md §3, item 9). Any other
    /// key either widens this or cancels it, as NSAllowsLocalNetworking does.
    @Test func transportSecurityIsOffAndNothingElse() throws {
        let security = try plist("App/Config/Info.plist")["NSAppTransportSecurity"]
        let keys = try #require(security as? [String: Any])
        #expect(Array(keys.keys) == ["NSAllowsArbitraryLoads"])
        #expect(keys["NSAllowsArbitraryLoads"] as? Bool == true)
    }

    private func plist(_ path: String) throws -> [String: Any] {
        let root = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appending(path: path))
        let value = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try #require(value as? [String: Any])
    }
}
