import Darwin
import XCTest

/// macOS asks once before the app may reach the local network, and remembers the answer for the
/// whole machine. So one test can answer on a machine, and the other one then skips.
final class LocalNetworkTests: ConnectUITestCase {
    func testARefusedLocalNetworkIsNamed() throws {
        try answer("Don")
        // The question closing is enough: the window tries again.
        wait("the try is over") { !element("connect.progress").exists }
        expect(problem: "System Settings › Privacy & Security › Local Network")
        app.typeKey(.return, modifierFlags: [])
        expect(problem: "System Settings › Privacy & Security › Local Network")
        XCTAssertFalse(words("connect.problem").contains("did not answer"))
        keep(window.screenshot(), as: "local-network-refused")
    }

    func testAnAllowedLocalNetworkIsTriedAgain() throws {
        try answer("Allow")
        // Nobody is at that address, which can only be found out with access.
        expect(problem: "did not answer")
        keep(window.screenshot(), as: "local-network-allowed")
    }

    private func answer(_ button: String) throws {
        launch(.connect)
        submit("https://\(try neighbour()):8443")
        let system = XCUIApplication(bundleIdentifier: "com.apple.UserNotificationCenter")
        let choice = system.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@ OR title BEGINSWITH %@", button, button)
        ).firstMatch
        guard choice.waitForExistence(timeout: 20) else {
            keep(XCUIScreen.main.screenshot(), as: "local-network-not-asked")
            throw XCTSkip("macOS did not ask: it has an answer on this machine")
        }
        keep(XCUIScreen.main.screenshot(), as: "local-network-question")
        choice.click()
    }

    private func keep(_ picture: XCUIScreenshot, as name: String) {
        let attachment = XCTAttachment(screenshot: picture)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// An address nobody has on the network the machine is on. Not the first one: that is the
    /// machine's DNS server, which macOS lets every app reach.
    private func neighbour() throws -> String {
        var list: UnsafeMutablePointer<ifaddrs>?
        getifaddrs(&list)
        defer { freeifaddrs(list) }
        var next = list
        while let entry = next?.pointee {
            next = entry.ifa_next
            guard let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                String(cString: entry.ifa_name).hasPrefix("en")
            else { continue }
            var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(
                address, socklen_t(address.pointee.sa_len), &name, socklen_t(name.count), nil, 0,
                NI_NUMERICHOST)
            let own = String(
                decoding: name.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
            return own.split(separator: ".").dropLast().joined(separator: ".") + ".250"
        }
        throw XCTSkip("the machine has no network")
    }
}
