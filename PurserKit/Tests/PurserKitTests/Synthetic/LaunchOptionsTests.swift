import Testing

@testable import PurserKit

@Suite struct LaunchOptionsTests {
    static let everything = [
        "PURSER_SYNTHETIC": "1", "PURSER_SYNTHETIC_ROWS": "250", "PURSER_START": "spending",
        "PURSER_APPEARANCE": "dark",
        "PURSER_SYNTHETIC_AGENT": "away",
        "PURSER_TEST_LINK": "purser://connect?url=https://purser.example.com",
        "PURSER_TEST_REFRESH_TOKEN": "purser_rt_synthetic.token", "PURSER_TEST_UNPAIRED": "1",
    ]

    @Test func anOrdinaryLaunchHasNone() {
        expectNone(LaunchOptions(environment: ["HOME": "/Users/example"]))
    }

    #if DEBUG
        @Test func aDebugBuildReadsEach() {
            let options = LaunchOptions(environment: Self.everything)
            #expect(options.synthetic)
            #expect(options.rows == 250)
            #expect(options.start == "spending")
            #expect(options.appearance == "dark")
            #expect(options.syntheticAgent == "away")
            #expect(options.testLink == "purser://connect?url=https://purser.example.com")
            #expect(options.testRefreshToken == "purser_rt_synthetic.token")
            #expect(options.testUnpaired)
        }

        @Test(arguments: ["", "0", "-5", "many"])
        func anUnusableRowCountIsTheDefault(rows: String) {
            #expect(LaunchOptions(environment: ["PURSER_SYNTHETIC_ROWS": rows]).rows == 50_000)
        }
    #else
        @Test func aReleaseBuildIgnoresEveryOne() {
            expectNone(LaunchOptions(environment: Self.everything))
        }
    #endif

    private func expectNone(_ options: LaunchOptions) {
        #expect(!options.synthetic)
        #expect(options.rows == 50_000)
        #expect(options.start == nil)
        #expect(options.appearance == nil)
        #expect(options.syntheticAgent == nil)
        #expect(options.testLink == nil)
        #expect(options.testRefreshToken == nil)
        #expect(!options.testUnpaired)
    }
}
