import Foundation
import Security
import Synchronization

/// Decides whether a server's certificate is trusted, for every request and for the live socket.
/// This is the only place that decision is made, and nothing here or elsewhere can skip it.
///
/// - Pinned: among the authorities the server presents, the one whose SHA-256 is the pin becomes
///   the only anchor. The system then checks the chain, the dates and the host name against it.
/// - System: the system's own check, unchanged.
final class TrustEvaluator: NSObject, URLSessionDelegate, URLSessionTaskDelegate {
    private let server: ServerAddress
    private let trust: ServerTrust
    /// Why the last connection was refused. URLSession itself only says "cancelled".
    private let lastRefusal = Mutex<PurserError?>(nil)
    var refusal: PurserError? { lastRefusal.withLock { $0 } }

    init(server: ServerAddress, trust: ServerTrust) {
        self.server = server
        self.trust = trust
    }

    func urlSession(
        _ session: URLSession, didReceive challenge: URLAuthenticationChallenge
    ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        // Any other challenge asks this Mac to identify itself, which it does only by signing in.
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
        else { return (.rejectProtectionSpace, nil) }
        guard let presented = challenge.protectionSpace.serverTrust else {
            return (.cancelAuthenticationChallenge, nil)
        }
        let refusal = refusal(of: presented)
        lastRefusal.withLock { $0 = refusal }
        if refusal != nil { return (.cancelAuthenticationChallenge, nil) }
        switch trust {
        case .pinned: return (.useCredential, URLCredential(trust: presented))
        case .system: return (.performDefaultHandling, nil)
        }
    }

    /// Nil when the server is trusted.
    func refusal(of presented: SecTrust) -> PurserError? {
        if case .pinned(let pin) = trust {
            let name = server.host.trimmingCharacters(in: ["[", "]"]) as CFString
            // First, because reading the chain already evaluates it, and that could fetch from an
            // address the certificate names. In this order: setting the policy allows fetching.
            guard SecTrustSetPolicies(presented, SecPolicyCreateSSL(true, name)) == errSecSuccess,
                SecTrustSetNetworkFetchAllowed(presented, false) == errSecSuccess
            else { return .untrusted("the certificate could not be checked") }
            let chain = SecTrustCopyCertificateChain(presented) as? [SecCertificate] ?? []
            // The first certificate is the server's own, never an authority.
            let authorities = chain.dropFirst()
            guard
                let authority = authorities.first(where: {
                    Fingerprint(of: SecCertificateCopyData($0) as Data) == pin
                })
            else {
                let top = authorities.last.map {
                    Fingerprint(of: SecCertificateCopyData($0) as Data)
                }
                return .identityChanged(pinned: pin.groups, presented: top?.groups)
            }
            guard
                SecTrustSetAnchorCertificates(presented, [authority] as CFArray) == errSecSuccess,
                SecTrustSetAnchorCertificatesOnly(presented, true) == errSecSuccess
            else { return .untrusted("the certificate could not be checked") }
        }
        var problem: CFError?
        if SecTrustEvaluateWithError(presented, &problem) { return nil }
        return .untrusted(Self.reason(problem.map(CFErrorGetCode)))
    }

    /// In our own words. The system's sentence quotes the name in the certificate, which whoever
    /// made it chose.
    static func reason(_ code: Int?) -> String {
        switch code.map(OSStatus.init(truncatingIfNeeded:)) {
        case errSecCertificateExpired: "it has expired"
        case errSecCertificateNotValidYet: "it is not valid yet"
        case errSecHostNameMismatch: "it is for another address"
        case errSecCertificateRevoked: "it was revoked"
        case errSecNotTrusted, errSecCreateChainFailed:
            "it was not issued by an authority this Mac trusts"
        case let code?: "the check ended with error \(code)"
        case nil: "the check gave no reason"
        }
    }

    /// The API uses no redirects, and one could carry a token elsewhere. None is followed.
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? { nil }
}
