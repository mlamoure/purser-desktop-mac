import Foundation
import Testing

@testable import PurserKit

@MainActor @Suite struct DevicesTests {
    private func open(_ app: SettingsApp) async -> DevicesModel {
        let model = DevicesModel(session: app.session)
        model.start()
        await eventually("reads them") { model.devices != nil }
        return model
    }

    @Test func signingOutNamesTheDeviceAndWhoseItIs() async throws {
        try await withSettings { app in
            let model = await open(app)
            let device = try #require(model.devices?.first { $0.name == "Kitchen Desktop" })
            #expect(
                device.question(forAdministrator: true)
                    == "Sign out Purser for Linux on Kitchen Desktop (kim@example.com)?")
            #expect(!device.question(forAdministrator: false).contains("kim@"))
            #expect(device.endsWith == "Revoke")
            #expect(model.devices?.filter(\.isThisMac).map(\.endsWith) == ["Sign Out"])
        }
    }

    @Test func aDeviceIsRenamedAndSignedOut() async throws {
        try await withSettings { app in
            let model = await open(app)
            let device = try #require(model.devices?.first { $0.name == "Workshop Laptop" })
            try await model.rename(device, to: " Shed Laptop ")
            await eventually("renamed") {
                model.devices?.contains { $0.name == "Shed Laptop" } == true
            }
            await #expect(throws: SettingsProblem("Enter a device name.")) {
                try await model.rename(device, to: "  ")
            }
            await #expect(throws: SettingsProblem.self) {
                try await model.rename(device, to: String(repeating: "x", count: 101))
            }
            try await model.revoke(device)
            await eventually("gone") {
                model.devices?.contains { $0.id == device.id } == false
            }
            #expect(app.server.with(\.writes).count == 2, "a refused name is not sent")
        }
    }

    @Test func aMemberSeesTheirOwn() async throws {
        try await withSettings(.member) { app in
            let model = await open(app)
            #expect(Set(model.devices?.map(\.email) ?? []) == ["kim@example.com"])
            #expect(DeviceWords.help(forAdministrator: false).contains("as you"))
            #expect(!DeviceWords.help(forAdministrator: false).contains("managing users"))
        }
    }

    @Test func theLinkComesWithItsFingerprintInGroups() async throws {
        try await withSettings { app in
            let link = try await open(app).connectLink()
            let groups = try #require(link.fingerprint).split(separator: " ")
            #expect(groups.count == 16 && groups.allSatisfy { $0.count == 4 })
            #expect(link.check?.contains("purser admin connect-link") == true)
            #expect(try ConnectLink(parsing: link.link).fingerprintGroups == link.fingerprint)
        }
    }

    @Test func whyHTTPSIsOffIsTheServersOwnSentence() async throws {
        let backend = SyntheticBackend(rows: 20)
        backend.answer("/connect") { _ in
            throw SyntheticRefusal(status: 503, sentence: "HTTPS is turned off on this Purser.")
        }
        try await withMac { mac in
            let session = AppSession(connect: mac.launch(), synthetic: backend)
            session.start()
            let model = DevicesModel(session: session)
            do {
                _ = try await model.connectLink()
                Issue.record("there is no link")
            } catch {
                #expect(ErrorWords(error).sentence == "HTTPS is turned off on this Purser.")
            }
        }
    }

    @Test func aConnectLinkFitsWithItsQuietZone() throws {
        let link =
            "purser://connect?url=https%3A%2F%2Fpurser.example.com%3A8443&fp=sha256%3A"
            + String(repeating: "0123456789abcdef", count: 4)
        let code = try #require(QRCode(link))
        // Sizes of a code go up by four from 21.
        #expect((code.side - 2 * QRCode.border - 21) % 4 == 0)
        #expect(!code.isDark(0, 0) && !code.isDark(1, 1))
        // Three corners have the finder: seven dark squares, then a light one.
        let (first, last) = (QRCode.border, code.side - QRCode.border - 1)
        for (x, y, step) in [(first, first, 1), (last, first, -1), (first, last, 1)] {
            #expect((0..<7).allSatisfy { code.isDark(x + $0 * step, y) })
            #expect(!code.isDark(x + 7 * step, y))
        }
        #expect(!(0..<7).allSatisfy { code.isDark(last - $0, last) })
        #expect(QRCode(String(repeating: "x", count: 5_000)) == nil)
    }
}
