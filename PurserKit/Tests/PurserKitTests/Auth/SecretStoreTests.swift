import Foundation
import Security
import Synchronization
import Testing

@testable import PurserKit

/// A keychain in memory that answers as macOS does. `entitled` false is an ad hoc build: the
/// data-protection keychain refuses every change with -34018, and a read finds nothing.
private final class FakeKeychain: Sendable {
    private let items = Mutex<[String: Data]>([:])
    private let failure = Mutex<OSStatus?>(nil)
    let entitled: Bool
    /// What the store asked for in its last new item. The rest of this stand-in ignores it.
    private let attributes = Mutex<[String: String]>([:])
    var lastAdded: [String: String] { attributes.withLock { $0 } }

    init(entitled: Bool) { self.entitled = entitled }

    var stored: [String: Data] { items.withLock { $0 } }
    func fail(with status: OSStatus?) { failure.withLock { $0 = status } }

    var calls: KeychainCalls {
        KeychainCalls(
            read: { [self] query in
                if let status = failure.withLock({ $0 }) { return (status, nil) }
                let data = stored[key(query)]
                return data == nil ? (errSecItemNotFound, nil) : (errSecSuccess, data)
            },
            add: { [self] query in
                let texts = query.map { ("\($0.key)", "\($0.value)") }
                attributes.withLock { $0 = Dictionary(uniqueKeysWithValues: texts) }
                return change(query) { items in
                    guard items[key(query)] == nil else { return errSecDuplicateItem }
                    items[key(query)] = query[kSecValueData] as? Data
                    return errSecSuccess
                }
            },
            update: { [self] query, new in
                let data = new[kSecValueData] as? Data
                return change(query) { items in
                    guard items[key(query)] != nil else { return errSecItemNotFound }
                    items[key(query)] = data
                    return errSecSuccess
                }
            },
            delete: { [self] query in
                change(query) { items in
                    items.removeValue(forKey: key(query)) == nil
                        ? errSecItemNotFound : errSecSuccess
                }
            })
    }

    private func change(
        _ query: [CFString: Any], _ work: (inout [String: Data]) -> OSStatus
    ) -> OSStatus {
        if query[kSecUseDataProtectionKeychain] != nil, !entitled {
            return errSecMissingEntitlement
        }
        if let status = failure.withLock({ $0 }) { return status }
        return items.withLock { work(&$0) }
    }

    private func key(_ query: [CFString: Any]) -> String {
        let keychain = query[kSecUseDataProtectionKeychain] == nil ? "login" : "protected"
        return "\(keychain) \(query[kSecAttrService] ?? "") \(query[kSecAttrAccount] ?? "")"
    }
}

@Suite struct SecretStoreTests {
    private let one = "https://a.example.com"
    private let two = "https://a.example.com:8443"

    @Test(arguments: [true, false])
    func eachServerHasItsOwnItem(entitled: Bool) async throws {
        let keychain = FakeKeychain(entitled: entitled)
        let store = KeychainStore(calls: keychain.calls)
        #expect(try await store.read(server: one) == nil)
        try await store.write("first", server: one)
        try await store.write("second", server: one)
        try await store.write("other", server: two)
        #expect(try await store.read(server: one) == "second")
        #expect(try await store.read(server: two) == "other")
        let place = entitled ? "protected" : "login"
        #expect(keychain.stored.keys.allSatisfy { $0.hasPrefix(place) })
        #expect(keychain.stored.count == 2)
        try await store.delete(server: one)
        try await store.delete(server: one)
        #expect(try await store.read(server: one) == nil)
        #expect(try await store.read(server: two) == "other")
    }

    @Test(arguments: [true, false])
    func anItemStaysOnThisMac(entitled: Bool) async throws {
        let keychain = FakeKeychain(entitled: entitled)
        try await KeychainStore(calls: keychain.calls).write("kept", server: one)
        let added = keychain.lastAdded
        #expect(added["\(kSecAttrSynchronizable)"] == "false")
        // The login keychain has no such attribute, and is never synchronised.
        #expect(
            added["\(kSecAttrAccessible)"]
                == (entitled ? "\(kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)" : nil))
    }

    @Test func anAdHocBuildFindsItsItemAfterARelaunch() async throws {
        let keychain = FakeKeychain(entitled: false)
        try await KeychainStore(calls: keychain.calls).write("kept", server: one)
        #expect(try await KeychainStore(calls: keychain.calls).read(server: one) == "kept")
    }

    @Test func aFailureIsReportedByItsStatus() async throws {
        let keychain = FakeKeychain(entitled: true)
        let store = KeychainStore(calls: keychain.calls)
        try await store.write("kept", server: one)
        keychain.fail(with: errSecInteractionNotAllowed)
        let failure = KeychainFailure(status: errSecInteractionNotAllowed)
        await #expect(throws: failure) { try await store.write("lost", server: one) }
        await #expect(throws: failure) { try await store.read(server: one) }
        await #expect(throws: failure) { try await store.delete(server: one) }
    }
}
