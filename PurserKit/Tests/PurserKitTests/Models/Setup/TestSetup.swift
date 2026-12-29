import Foundation
import Synchronization

@testable import PurserKit

/// What a new Purser server does until it is set up, in front of `TestPurser`. All made up.
final class TestSetup: Sendable {
    static let code = "ABCD-EFGH-JKLM-NPQR"
    static let resetCode = "WXYZ-2345-6789-WXYZ"
    static let password = "synthetic pass "
    static let key = "synthetic-key-0123456789"

    struct State {
        var needsSetup = true
        /// The browser sessions that are open.
        var sessions: Set<String> = []
        var opened = 0
        /// The server cannot be told to end one.
        var refusesLogout = false
        /// It does the next write and the answer is lost.
        var losesAnswer = false
        /// It does not say whether it is set up.
        var failsStatus = false
        /// Answers every write before the sign-in, in place of the server.
        var refusal: (status: Int, headers: [String: String], body: String)?
        var scopes = ["read", "write", "admin"]
        var isKeyRecorded = false
        var accounts = "[]"
        var connections = "[]"
        var discovered = "[]"
        var hasToken = false
        var failsSync = false
        var failsReads = false
        var tokensTaken: [String] = []
        /// "POST /auth/setup", in order.
        var requests: [String] = []
        /// Whether a cookie was ever sent.
        var sawCookie = false
    }

    private let state = Mutex(State())

    func with<T: Sendable>(_ work: @Sendable (inout State) -> T) -> T {
        state.withLock { work(&$0) }
    }

    func count(_ request: String) -> Int { with { $0.requests.count { $0 == request } } }

    func serve(_ purser: TestPurser) {
        purser.state.with { state in
            state.others = { [self] in answer($0, isSignedIn: $1) }
        }
    }

    private typealias Answer = TestHTTPServer.Answer

    private func answer(
        _ request: TestHTTPServer.Request, isSignedIn: Bool
    ) -> TestHTTPServer.Answer? {
        with { state in
            let name = "\(request.method) \(request.path)"
            state.requests.append(name)
            if request.headers["cookie"] != nil { state.sawCookie = true }
            let body = (try? Coding.decoder.decode(JSONValue.self, from: request.body)) ?? .null
            switch name {
            case "GET /auth/setup/status":
                if state.failsStatus { return .json("{}", status: 503) }
                return .json(#"{"setup_needed":\#(state.needsSetup)}"#)
            case "GET /auth/methods":
                return .json(
                    #"{"password":true,"oidc":false,"#
                        + #""forgot_password_url":"https://docs.example.com/password"}"#)
            case "POST /auth/setup":
                if let refusal = state.refusal { return Self.refuse(refusal) }
                if !state.needsSetup {
                    return .json(#"{"detail":"setup already completed"}"#, status: 409)
                }
                guard body.text("setup_code") == Self.code else {
                    return .json(#"{"detail":"That setup code is not right."}"#, status: 403)
                }
                state.needsSetup = false
                return Self.open(&state, status: 201)
            case "POST /auth/password/reset":
                if let refusal = state.refusal { return Self.refuse(refusal) }
                guard body.text("code") == Self.resetCode else {
                    return .json(
                        #"{"detail":"That email and code do not match, or it has expired."}"#,
                        status: 403)
                }
                return Self.open(&state, status: 200)
            case "POST /auth/logout":
                let token = request.headers["authorization"]?.replacing("Bearer ", with: "") ?? ""
                if state.refusesLogout { return .json("{}", status: 503) }
                return state.sessions.remove(token) == nil
                    ? .json(#"{"detail":"missing"}"#, status: 401) : .json("{}")
            default: return isSignedIn ? Self.read(name, body, &state) : nil
            }
        }
    }

    private static func read(
        _ name: String, _ body: JSONValue, _ state: inout State
    ) -> TestHTTPServer.Answer? {
        if state.failsReads, name.hasPrefix("GET") { return .json("{}", status: 503) }
        switch name {
        case "GET /auth/me":
            let scopes = state.scopes.map { "\"\($0)\"" }.joined(separator: ",")
            return .json(
                #"{"user":{"email":"admin@example.com","display_name":null},"scopes":[\#(scopes)]}"#
            )
        case "GET /config":
            let date = state.isKeyRecorded ? "\"2026-12-01T09:00:00Z\"" : "null"
            return .json(#"{"encryption":{"key_acknowledged_at":\#(date)}}"#)
        case "GET /accounts": return .json(state.accounts)
        case "GET /connections": return .json(state.connections)
        case "GET /connections/c1/discovered": return .json(state.discovered)
        case "GET /tokens": return .json(state.hasToken ? #"[{"kind":"api"}]"# : "[]")
        case "GET /auth/encryption-key":
            return state.isKeyRecorded
                ? .json(#"{"detail":"already acknowledged"}"#, status: 410)
                : .json(#"{"key":"\#(Self.key)","fingerprint":"ab12","acknowledged":false}"#)
        case "POST /auth/encryption-key/ack":
            state.isKeyRecorded = true
            return .json("{}")
        case "POST /connections":
            state.tokensTaken.append(body.text("setup_token") ?? "")
            state.connections = connection(fetched: false)
            return .json(#"{"id":"c1","provider":"simplefin"}"#, status: 201)
        case "POST /connections/c1/sync":
            if state.failsSync { return .json(#"{"detail":"The bank is away"}"#, status: 502) }
            state.connections = connection(fetched: true)
            state.discovered = #"[{"external_id":"x1","name":"Checking","org":"Example Bank"}]"#
            return .json("{}")
        default: return nil
        }
    }

    static func connection(fetched: Bool) -> String {
        let date = fetched ? "\"2026-12-01T09:00:00Z\"" : "null"
        return #"[{"id":"c1","provider":"simplefin","status":"active","last_fetch_at":\#(date)}]"#
    }

    private static func refuse(
        _ refusal: (status: Int, headers: [String: String], body: String)
    ) -> Answer {
        Answer(
            status: refusal.status,
            headers: refusal.headers.merging(["Content-Type": "application/json"]) { $1 },
            body: Data(refusal.body.utf8))
    }

    private static func open(_ state: inout State, status: Int) -> Answer {
        if state.losesAnswer { return .json("", status: 502) }
        state.opened += 1
        let session = "temporary-session-\(state.opened)"
        state.sessions.insert(session)
        return Answer(
            status: status,
            headers: [
                "Content-Type": "application/json",
                "Set-Cookie": "purser_session=\(session); HttpOnly; Path=/; SameSite=lax; Secure",
            ], body: Data(#"{"email":"admin@example.com"}"#.utf8))
    }
}
