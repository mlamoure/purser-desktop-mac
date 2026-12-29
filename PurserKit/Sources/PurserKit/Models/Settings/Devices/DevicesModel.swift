import Foundation
import Observation

/// The signed-in devices: the person's own, or everybody's for an administrator.
@MainActor @Observable public final class DevicesModel {
    /// Nil until they are read.
    public private(set) var devices: [SignedInDevice]?
    public private(set) var problem: ErrorWords?

    @ObservationIgnored private unowned let session: AppSession
    @ObservationIgnored private var watch: Watch?

    public init(session: AppSession) { self.session = session }

    public func start() {
        guard watch == nil else { return }
        watch = session.reads?.watch(.get("/oauth/grants"), as: [SignedInDevice].self) {
            [weak self] in
            switch $0 {
            case .success(let devices):
                self?.devices = devices
                self?.problem = nil
            case .failure(let error): self?.problem = ErrorWords(error)
            }
        }
    }

    public func stop() { watch = nil }

    /// An empty name is refused here, as the web's Save waits for one.
    public func rename(_ device: SignedInDevice, to name: String) async throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw SettingsProblem("Enter a device name.") }
        guard name.unicodeScalars.count <= DeviceWords.nameLimit else {
            throw SettingsProblem("Use up to \(DeviceWords.nameLimit) characters for the name.")
        }
        if name == device.name { return }
        try await write(
            .json("PATCH", "/oauth/grants/\(device.id)", ["device_name": .string(name)]))
    }

    /// Ends another device's sign-in. This Mac's own ends with the app's Sign Out.
    public func revoke(_ device: SignedInDevice) async throws {
        precondition(!device.isThisMac)
        try await write(APIRequest(method: "DELETE", path: "/oauth/grants/\(device.id)"))
    }

    private func write(_ request: APIRequest) async throws {
        guard let client = session.client else { throw PurserError.signedOut("") }
        try await client.write(request)
        session.reads?.refresh("/oauth/grants")
    }

    /// The link another device connects with. Throws why there is none, HTTPS that is off for
    /// example, in the server's words.
    public func connectLink() async throws -> DeviceLink {
        guard let client = session.client else { throw PurserError.signedOut("") }
        return try await client.get(.get("/connect"), as: DeviceLink.self)
    }
}
