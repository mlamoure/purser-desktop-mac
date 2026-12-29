import CryptoKit
import Foundation
import Security

/// A certificate authority made for one test, shaped like the server's own: EC P-256, no further
/// authorities under it, 90-day server certificates. Nothing is written to disk or a keychain.
struct TestAuthority {
    let der: Data
    private let key = P256.Signing.PrivateKey()
    private let name: Data

    var fingerprint: String { SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined() }
    var certificate: SecCertificate { SecCertificateCreateWithData(nil, der as CFData)! }

    init(_ commonName: String = "Synthetic Purser authority") {
        name = DER.name(commonName)
        der = Self.certificate(
            subject: name, key: key.publicKey, issuer: name, signedBy: key,
            valid: -86_400...20 * 365 * 86_400,
            extensions: [
                DER.basicConstraints(authority: true),
                DER.keyUsage(0b0000_0110, unusedBits: 1),
            ])
    }

    /// A server certificate for these names, with its key. `valid` is in seconds from now.
    func identity(
        for hosts: [String], valid: ClosedRange<TimeInterval> = -86_400...90 * 86_400
    ) -> SecIdentity {
        let leafKey = P256.Signing.PrivateKey()
        let leaf = Self.certificate(
            subject: DER.name("Purser"), key: leafKey.publicKey, issuer: name, signedBy: key,
            valid: valid,
            extensions: [
                DER.basicConstraints(authority: false),
                DER.keyUsage(0b1000_0000, unusedBits: 7),
                DER.serverAuthentication, DER.subjectAlternativeNames(hosts),
            ])
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate,
        ]
        let secKey = SecKeyCreateWithData(
            leafKey.x963Representation as CFData, attributes as CFDictionary, nil)!
        return SecIdentityCreate(nil, SecCertificateCreateWithData(nil, leaf as CFData)!, secKey)!
    }

    private static func certificate(
        subject: Data, key: P256.Signing.PublicKey, issuer: Data, signedBy: P256.Signing.PrivateKey,
        valid: ClosedRange<TimeInterval>, extensions: [Data]
    ) -> Data {
        let ecdsaWithSHA256 = DER.sequence(
            DER.oid([0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02]))
        let serial = Data([0x01] + (0..<15).map { _ in UInt8.random(in: 0...255) })
        let body = DER.sequence(
            DER.tag(0xA0, DER.tag(0x02, Data([2]))), DER.tag(0x02, serial), ecdsaWithSHA256, issuer,
            DER.sequence(DER.time(valid.lowerBound), DER.time(valid.upperBound)), subject,
            key.derRepresentation, DER.tag(0xA3, DER.sequence(extensions)))
        let signature = try! signedBy.signature(for: body).derRepresentation
        return DER.sequence(body, ecdsaWithSHA256, DER.tag(0x03, Data([0]) + signature))
    }
}

/// Just enough DER to write a certificate.
private enum DER {
    static func tag(_ tag: UInt8, _ content: Data) -> Data {
        let count = content.count
        let length: [UInt8] =
            count < 128
            ? [UInt8(count)]
            : count < 256
                ? [0x81, UInt8(count)] : [0x82, UInt8(count >> 8), UInt8(count & 0xFF)]
        return Data([tag] + length) + content
    }

    static func sequence(_ parts: Data...) -> Data { sequence(parts) }
    static func sequence(_ parts: [Data]) -> Data { tag(0x30, parts.reduce(Data(), +)) }
    static func oid(_ bytes: [UInt8]) -> Data { tag(0x06, Data(bytes)) }

    static func name(_ commonName: String) -> Data {
        sequence(tag(0x31, sequence(oid([0x55, 0x04, 0x03]), tag(0x0C, Data(commonName.utf8)))))
    }

    static func time(_ fromNow: TimeInterval) -> Data {
        let digits = Date(timeIntervalSinceNow: fromNow).formatted(.iso8601)
            .filter { $0.isNumber || $0 == "Z" }
        // RFC 5280: two-digit years until 2050.
        return digits < "2050"
            ? tag(0x17, Data(digits.dropFirst(2).utf8)) : tag(0x18, Data(digits.utf8))
    }

    private static func `extension`(_ id: UInt8, critical: Bool, _ value: Data) -> Data {
        sequence(
            [oid([0x55, 0x1D, id])] + (critical ? [tag(0x01, Data([0xFF]))] : [])
                + [tag(0x04, value)])
    }

    static func basicConstraints(authority: Bool) -> Data {
        `extension`(
            0x13, critical: true,
            authority
                ? sequence(tag(0x01, Data([0xFF])), tag(0x02, Data([0]))) : sequence())
    }

    static func keyUsage(_ bits: UInt8, unusedBits: UInt8) -> Data {
        `extension`(0x0F, critical: true, tag(0x03, Data([unusedBits, bits])))
    }

    static let serverAuthentication = `extension`(
        0x25, critical: false, sequence(oid([0x2B, 0x06, 0x01, 0x05, 0x05, 0x07, 0x03, 0x01])))

    static func subjectAlternativeNames(_ hosts: [String]) -> Data {
        `extension`(
            0x11, critical: false,
            sequence(
                hosts.map { host in
                    let address = host.split(separator: ".").compactMap { UInt8($0) }
                    return address.count == 4
                        ? tag(0x87, Data(address)) : tag(0x82, Data(host.utf8))
                }))
    }
}
