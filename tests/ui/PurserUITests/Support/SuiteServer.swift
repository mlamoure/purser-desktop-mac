import CryptoKit
import Foundation
import Network

/// The tests' own way to the synthetic server: its controls, and a person signing in.
struct SuiteServer: Sendable {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ what: String) { errorDescription = what }
    }

    let configuration: SuiteConfiguration
    let address: URL

    init(_ configuration: SuiteConfiguration) throws {
        self.configuration = configuration
        guard let link = URLComponents(string: configuration.link),
            let text = link.queryItems?.first(where: { $0.name == "url" })?.value,
            let address = URL(string: text)
        else { throw Failure("the connection link has no address: \(configuration.link)") }
        self.address = address
    }

    // MARK: Controls

    @discardableResult
    func control(_ action: SuiteControl) throws -> [String: Any] {
        let (name, body) = action.request
        var request = URLRequest(url: address.appending(path: "_suite/\(name)"))
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue(configuration.controlKey, forHTTPHeaderField: "X-Suite-Control")
        let (status, _, data) = try Browser(configuration).send(request)
        guard status == 200 else {
            throw Failure("control \(name): \(status) \(String(decoding: data, as: UTF8.self))")
        }
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }

    // MARK: Signing in

    /// A new device's refresh token, for a test that starts signed in. Each is good for one launch:
    /// the app replaces it when it uses it.
    func refreshToken(device: String = "Test Machine") throws -> String {
        let verifier = Self.random(48)
        let state = Self.random(12)
        let callback = "http://127.0.0.1:49152/callback"
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        var authorize = URLComponents(
            url: address.appending(path: "oauth/authorize"), resolvingAgainstBaseURL: false)!
        authorize.queryItems = [
            ("response_type", "code"), ("client_id", "purser-mac"), ("redirect_uri", callback),
            ("state", state), ("code_challenge", challenge), ("code_challenge_method", "S256"),
            ("device_name", device),
        ].map { URLQueryItem(name: $0.0, value: $0.1) }

        let browser = Browser(configuration)
        let back = try allow(authorize.url!, in: browser)
        guard let code = back.queryItems?.first(where: { $0.name == "code" })?.value else {
            throw Failure("the sign-in returned no code: \(back)")
        }
        let (status, _, data) = try browser.post(
            address.appending(path: "oauth/token"),
            [
                "grant_type": "authorization_code", "client_id": "purser-mac", "code": code,
                "redirect_uri": callback, "code_verifier": verifier,
            ])
        let answer = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard status == 200, let token = answer?["refresh_token"] as? String else {
            throw Failure("the token request answered \(status)")
        }
        return token
    }

    /// Does what a person does in the browser with the address the app gives them: signs in, allows
    /// the device, and is sent back to the app's own listener. The suite's administrator, when
    /// nobody is named.
    func completeSignIn(
        _ authorize: URL, email: String? = nil, password: String? = nil
    ) throws {
        let back = try allow(
            authorize, in: Browser(configuration), email: email, password: password)
        try Self.deliver(back)
    }

    /// Signs in and allows the device; the address the browser is then sent to.
    private func allow(
        _ authorize: URL, in browser: Browser, email: String? = nil, password: String? = nil
    ) throws -> URLComponents {
        _ = try browser.get(authorize)  // to Purser's sign-in page, with the request in a cookie
        let signIn = try browser.post(
            address.appending(path: "authorize/password"),
            [
                "email": email ?? configuration.email,
                "password": password ?? configuration.password,
            ])
        guard signIn.status == 303 else { throw Failure("the sign-in answered \(signIn.status)") }
        let consent = try browser.post(
            address.appending(path: "authorize/consent"), ["allow": "true"])
        guard let location = consent.headers["Location"], let back = URLComponents(string: location)
        else { throw Failure("the consent page answered \(consent.status) and led nowhere") }
        return back
    }

    /// The browser's last request, to the app's listener. A plain connection, because the system
    /// refuses unencrypted web requests from a test.
    private static func deliver(_ back: URLComponents) throws {
        guard let host = back.host,
            let port = back.port.flatMap({ NWEndpoint.Port(rawValue: UInt16($0)) })
        else { throw Failure("not a loopback address: \(back)") }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: .tcp)
        let result = Handoff<Result<Data, any Error>>()
        let query = back.percentEncodedQuery.map { "?\($0)" } ?? ""
        let request =
            "GET \(back.path)\(query) HTTP/1.1\r\nHost: \(host):\(port)\r\nConnection: close\r\n\r\n"
        connection.start(queue: .global())
        connection.send(
            content: Data(request.utf8),
            completion: .contentProcessed { error in
                if let error { result.give(.failure(error)) }
            })
        connection.receive(minimumIncompleteLength: 12, maximumLength: 65_536) {
            data, _, _, error in
            result.give(error.map { .failure($0) } ?? .success(data ?? Data()))
        }
        defer { connection.cancel() }
        guard let answer = try result.take(seconds: 10)?.get(),
            String(decoding: answer, as: UTF8.self).hasPrefix("HTTP/1.1 200")
        else { throw Failure("the app's listener did not answer the sign-in") }
    }

    private static func random(_ bytes: Int) -> String {
        base64URL(Data((0..<bytes).map { _ in UInt8.random(in: .min ... .max) }))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

/// A small browser: keeps cookies, does not follow the last redirect, and trusts only the suite's
/// authorities.
private final class Browser: NSObject, URLSessionTaskDelegate, Sendable {
    private let anchors: [SecCertificate]
    private let session: URLSession

    init(_ configuration: SuiteConfiguration) {
        anchors = configuration.authorities.compactMap { pem in
            let body = pem.split(separator: "\n").filter { !$0.hasPrefix("-----") }.joined()
            return Data(base64Encoded: body).flatMap {
                SecCertificateCreateWithData(nil, $0 as CFData)
            }
        }
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 60
        session = URLSession(configuration: settings)
        super.init()
    }

    typealias Answer = (status: Int, headers: [String: String], body: Data)

    func get(_ url: URL) throws -> Answer { try send(URLRequest(url: url)) }

    func post(_ url: URL, _ fields: [String: String]) throws -> Answer {
        var form = URLComponents()
        form.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        // A form reads "+" as a space; a query leaves it alone.
        request.httpBody = Data(
            (form.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        return try send(request)
    }

    /// Waits for the answer: a test is a sequence of steps, on the main thread.
    func send(_ request: URLRequest) throws -> Answer {
        let result = Handoff<Result<Answer, any Error>>()
        let task = session.dataTask(with: request) { data, response, error in
            guard let response = response as? HTTPURLResponse else {
                return result.give(.failure(error ?? URLError(.badServerResponse)))
            }
            var headers: [String: String] = [:]
            for (name, value) in response.allHeaderFields { headers["\(name)"] = "\(value)" }
            result.give(.success((response.statusCode, headers, data ?? Data())))
        }
        task.delegate = self
        task.resume()
        guard let answer = result.take(seconds: 70) else { throw URLError(.timedOut) }
        return try answer.get()
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler:
            @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard let trust = challenge.protectionSpace.serverTrust else {
            return completionHandler(.performDefaultHandling, nil)
        }
        SecTrustSetAnchorCertificates(trust, anchors as CFArray)
        SecTrustSetAnchorCertificatesOnly(trust, true)
        if SecTrustEvaluateWithError(trust, nil) {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
}

/// One value handed from a callback to the thread that waits for it. The first one counts.
final class Handoff<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private let ready = DispatchSemaphore(value: 0)
    private var value: Value?

    func give(_ value: Value) {
        lock.withLock {
            guard self.value == nil else { return }
            self.value = value
            ready.signal()
        }
    }

    func take(seconds: Double) -> Value? {
        _ = ready.wait(timeout: .now() + seconds)
        return lock.withLock { value }
    }
}
