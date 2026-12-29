import Testing

@testable import PurserKit

@Suite struct VersionWindowTests {
    @Test(arguments: [
        "", "2026", "2026.12", "2026.12.5.1", "2026.13.1", "2026.0.1", "2026.01.1", "2026.12.05",
        "26.12.1", "2026.12.1rc1", "2026.12.-1", " 2026.12.1", "0.18.0", "vv2026.12.1", "2026..1",
        "2026.12.99999999999999999999",
    ])
    func onlyACalVerReads(text: String) {
        #expect(CalVer(text) == nil)
    }

    @Test func releasesOrderByNumber() throws {
        let release = { (text: String) in try #require(CalVer(text)) }
        #expect(try release("2026.12.10") > release("2026.12.9"))
        #expect(try release("2027.1.1") > release("2026.12.99"))
        #expect(try release("2026.10.1") > release("2026.9.30"))
        #expect(try release("v2027.1.0").description == "2027.1.0")
    }

    @Test(arguments: [
        ("2026.12.6", "2026.12.6", "2026.12.5"), ("2026.12.5", "2026.12.6", "2026.12.5"),
        ("2026.12.9", "2027.1.1", "2026.12.9"), ("2026.12.6", "2026.12.6", nil),
    ])
    func theseWorkTogether(app: String, server: String, oldest: String?) {
        #expect(VersionWindow(app: app, server: server, oldestClient: oldest).refusal == nil)
    }

    @Test func theRefusalSaysWhichSideNeedsAnUpdate() throws {
        let old = VersionWindow(app: "2026.12.4", server: "2026.12.6", oldestClient: "2026.12.5")
        #expect(try #require(old.refusal).contains("Update Purser for Mac to 2026.12.6"))
        let new = VersionWindow(app: "2026.12.6", server: "2026.12.5", oldestClient: "2026.12.4")
        #expect(try #require(new.refusal).contains("Update Purser on the server to 2026.12.6"))
        let only = VersionWindow(app: "2026.12.5", server: "2026.12.6", oldestClient: nil)
        #expect(try #require(only.refusal).contains("Update Purser for Mac"))
    }

    /// The oldest server an app accepts is the one of its own release.
    @Test func aServerOneReleaseBehindIsRefusedAndOneAheadIsNot() throws {
        let behind = VersionWindow(app: "2027.1.0", server: "2026.12.9", oldestClient: "2026.12.6")
        #expect(
            behind.refusal == "This app (2027.1.0) needs Purser 2027.1.0 on the server, "
                + "which runs 2026.12.9. Update Purser on the server to 2027.1.0.")
        let same = VersionWindow(app: "2027.1.0", server: "2027.1.0", oldestClient: "2026.12.9")
        #expect(same == .supported(update: nil))
        let ahead = VersionWindow(app: "2027.1.0", server: "2027.1.1", oldestClient: "2027.1.0")
        let newer = try #require(CalVer("2027.1.1"))
        #expect(ahead == .supported(update: newer))
    }

    @Test(arguments: [
        (nil, nil), ("dev", nil), ("2026.12.6", "soon"), ("<b>", "2026.12.6"),
    ])
    func aVersionThatCannotBeReadIsRefused(server: String?, oldest: String?) throws {
        let window = VersionWindow(app: "2026.12.6", server: server, oldestClient: oldest)
        #expect(!(try #require(window.refusal).contains("<b>")))
    }

    @Test func anAppWithoutAVersionConnectsToNothing() {
        #expect(VersionWindow(app: "0.0.0", server: "2026.12.6", oldestClient: nil).refusal != nil)
    }
}
