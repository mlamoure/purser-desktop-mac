import Foundation
import Security
import Synchronization

/// Where the refresh token is kept, one per server address. The access token is never given to it.
public protocol SecretStore: Sendable {
    /// Whether what is stored outlives the app.
    var isPersistent: Bool { get }
    func read(server: String) async throws -> String?
    func write(_ token: String, server: String) async throws
    func delete(server: String) async throws
}

/// Forgets everything when the app quits.
public final class MemoryStore: SecretStore {
    private let tokens = Mutex<[String: String]>([:])
    public let isPersistent = false

    public init() {}

    public func read(server: String) -> String? { tokens.withLock { $0[server] } }
    public func write(_ token: String, server: String) { tokens.withLock { $0[server] = token } }
    public func delete(server: String) { tokens.withLock { $0[server] = nil } }
}

/// A Keychain call that failed, by its status alone.
struct KeychainFailure: Error, Equatable {
    let status: OSStatus
}

/// The Keychain: one item per server address, on this Mac only, readable once the person has
/// logged in (the app refreshes behind a locked screen).
///
/// The data-protection keychain, which admits this app by its signature, is used when the build is
/// entitled to it. An ad hoc build is not, and uses the login keychain.
public final class KeychainStore: SecretStore {
    public let isPersistent = true
    private let calls: KeychainCalls
    /// The Keychain can wait for the person, so it never holds up a thread others need. One call
    /// at a time also keeps writes in order.
    private let queue = DispatchQueue(label: "io.github.mlamoure.Purser.keychain")
    /// Used on `queue` only, once the first call has found out.
    private let dataProtection = Mutex<Bool?>(nil)

    static let service = "io.github.mlamoure.Purser.sign-in"

    public convenience init() { self.init(calls: .system) }

    init(calls: KeychainCalls) { self.calls = calls }

    public func read(server: String) async throws -> String? {
        try await onQueue { [self] in
            var query = item(server)
            query[kSecReturnData] = true
            query[kSecMatchLimit] = kSecMatchLimitOne
            let (status, data) = calls.read(query)
            if status == errSecItemNotFound { return nil }
            try check(status)
            return data.map { String(decoding: $0, as: UTF8.self) }
        }
    }

    public func write(_ token: String, server: String) async throws {
        try await onQueue { [self] in
            let data = Data(token.utf8)
            // Replaced in place, so there is no moment without a token.
            var status = calls.update(item(server), [kSecValueData: data])
            if status == errSecItemNotFound {
                var new = item(server)
                new[kSecValueData] = data
                new[kSecAttrLabel] = "Purser sign-in (\(server))"
                new[kSecAttrSynchronizable] = false
                if usesDataProtection() {
                    new[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                }
                status = calls.add(new)
            }
            try check(status)
        }
    }

    public func delete(server: String) async throws {
        try await onQueue { [self] in
            let status = calls.delete(item(server))
            if status != errSecItemNotFound { try check(status) }
        }
    }

    private func item(_ server: String) -> [CFString: Any] {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service,
            kSecAttrAccount: server,
        ]
        if usesDataProtection() { query[kSecUseDataProtectionKeychain] = true }
        return query
    }

    /// Asked by deleting an item that never exists. A build without the entitlement is refused
    /// that, but a read would only say "not found".
    private func usesDataProtection() -> Bool {
        dataProtection.withLock { known in
            if let known { return known }
            let status = calls.delete([
                kSecClass: kSecClassGenericPassword, kSecAttrService: "\(Self.service).probe",
                kSecUseDataProtectionKeychain: true,
            ])
            let entitled = status != errSecMissingEntitlement
            known = entitled
            return entitled
        }
    }

    private func check(_ status: OSStatus) throws {
        if status != errSecSuccess { throw KeychainFailure(status: status) }
    }

    private func onQueue<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T
    {
        try await withCheckedThrowingContinuation { done in
            queue.async { done.resume(with: Result(catching: work)) }
        }
    }
}

/// The four Keychain calls, so the tests never touch a real keychain.
struct KeychainCalls: Sendable {
    var read: @Sendable ([CFString: Any]) -> (OSStatus, Data?)
    var add: @Sendable ([CFString: Any]) -> OSStatus
    var update: @Sendable ([CFString: Any], [CFString: Any]) -> OSStatus
    var delete: @Sendable ([CFString: Any]) -> OSStatus

    static let system = KeychainCalls(
        read: { query in
            var found: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &found)
            return (status, found as? Data)
        },
        add: { SecItemAdd($0 as CFDictionary, nil) },
        update: { SecItemUpdate($0 as CFDictionary, $1 as CFDictionary) },
        delete: { SecItemDelete($0 as CFDictionary) })
}
