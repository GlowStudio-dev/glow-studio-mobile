import Foundation
import CryptoKit
import AuthenticationServices
import UIKit

/// Nøklene for «Styr hjemmefra». Lagres kryptert i nøkkelringen, aldri i filer eller logger.
struct RemoteAuth: Codable, Equatable {
    var access: String
    var refresh: String
    var expires: Date
    var appKey: String?          // hue-application-key for Bridgen via skyen
}

enum RemoteError: LocalizedError {
    case notConfigured, cancelled, denied, failed(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: return String(localized: "Control from away isn’t available in this version.")
        case .cancelled: return String(localized: "Sign-in was cancelled.")
        case .denied: return String(localized: "Access was not granted in the Hue account.")
        case .failed(let s): return String(localized: "Couldn’t connect via the Hue account (\(s)).")
        }
    }
}

/// Philips Hue Remote API: innlogging med Hue-kontoen (OAuth2 med PKCE) og kommandoer via api.meethue.com/route.
enum HueRemote {
    static let base = "https://api.meethue.com"
    static let callbackScheme = "glowstudio"
    static let redirect = "glowstudio://hue-auth"

    static var clientID: String { Bundle.main.object(forInfoDictionaryKey: "HueClientID") as? String ?? "" }
    static var clientSecret: String { Bundle.main.object(forInfoDictionaryKey: "HueClientSecret") as? String ?? "" }
    static var isConfigured: Bool { !clientID.isEmpty && !clientSecret.isEmpty && !clientSecret.hasPrefix("$(") }

    static var saved: RemoteAuth? { Keychain.codable(RemoteAuth.self, "hue-remote") }
    static func save(_ a: RemoteAuth?) { Keychain.setCodable(a, for: "hue-remote") }

    private static func b64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func random(_ n: Int) -> String {
        var b = [UInt8](repeating: 0, count: n)
        _ = SecRandomCopyBytes(kSecRandomDefault, n, &b)
        return b64url(Data(b))
    }

    /// Logger inn på Philips' egen side i et eget vindu, og kobler til Bridgen via skyen.
    @MainActor
    static func signIn(device: String) async throws -> RemoteAuth {
        guard isConfigured else { throw RemoteError.notConfigured }
        let verifier = random(48)
        let challenge = b64url(Data(SHA256.hash(data: Data(verifier.utf8))))
        let state = random(24)
        var c = URLComponents(string: "\(base)/v2/oauth2/authorize")!
        c.queryItems = [
            .init(name: "client_id", value: clientID),
            .init(name: "response_type", value: "code"),
            .init(name: "state", value: state),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "code_challenge", value: challenge),
            .init(name: "deviceid", value: UIDevice.current.identifierForVendor?.uuidString ?? "glowstudio"),
            .init(name: "devicename", value: String(device.prefix(30))),
        ]
        let callback = try await AuthSession.run(url: c.url!, scheme: callbackScheme)
        let q = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard q.first(where: { $0.name == "state" })?.value == state else { throw RemoteError.failed("state") }
        guard let code = q.first(where: { $0.name == "code" })?.value else { throw RemoteError.denied }
        var auth = try await token(["grant_type": "authorization_code", "code": code, "code_verifier": verifier])
        auth.appKey = try await linkApp(auth)
        save(auth)
        return auth
    }

    /// Fornyer tilgangen når den snart går ut (den varer ca. 7 dager).
    static func fresh() async throws -> RemoteAuth? {
        guard var a = saved else { return nil }
        if a.expires.timeIntervalSinceNow > 24 * 3600 { return a }
        let n = try await token(["grant_type": "refresh_token", "refresh_token": a.refresh])
        a.access = n.access; a.refresh = n.refresh; a.expires = n.expires
        save(a)
        return a
    }

    static func signOut() { save(nil) }

    private static func token(_ form: [String: String]) async throws -> RemoteAuth {
        var r = URLRequest(url: URL(string: "\(base)/v2/oauth2/token")!)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.setValue("Basic " + Data("\(clientID):\(clientSecret)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        var c = URLComponents()
        c.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
        r.httpBody = (c.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: r)
        guard (resp as? HTTPURLResponse)?.statusCode == 200,
              let j = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = j["access_token"] as? String, let refresh = j["refresh_token"] as? String else {
            throw RemoteError.failed("token \((resp as? HTTPURLResponse)?.statusCode ?? 0)")
        }
        let secs = (j["expires_in"] as? Double) ?? Double(j["expires_in"] as? String ?? "") ?? 604_799
        return RemoteAuth(access: access, refresh: refresh, expires: Date().addingTimeInterval(secs))
    }

    /// Lager en app-nøkkel på Bridgen gjennom skyen (som å trykke på knappen, men eksternt).
    private static func linkApp(_ a: RemoteAuth) async throws -> String {
        func call(_ method: String, _ path: String, _ body: [String: Any]) async throws -> Any {
            var r = URLRequest(url: URL(string: "\(base)/route\(path)")!)
            r.httpMethod = method
            r.setValue("Bearer \(a.access)", forHTTPHeaderField: "Authorization")
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, _) = try await URLSession.shared.data(for: r)
            return try JSONSerialization.jsonObject(with: data)
        }
        _ = try await call("PUT", "/api/0/config", ["linkbutton": true])
        let res = try await call("POST", "/api", ["devicetype": "glow_studio#remote"])
        guard let arr = res as? [[String: Any]], let user = (arr.first?["success"] as? [String: Any])?["username"] as? String else {
            throw RemoteError.failed("bridge")
        }
        return user
    }
}

/// Viser Philips' innloggingsside i et sikkert systemvindu og venter på svaret.
@MainActor
final class AuthSession: NSObject, ASWebAuthenticationPresentationContextProviding {
    private static var current: AuthSession?
    private var session: ASWebAuthenticationSession?

    static func run(url: URL, scheme: String) async throws -> URL {
        let me = AuthSession()
        current = me
        defer { current = nil }
        return try await withCheckedThrowingContinuation { cont in
            let s = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { result, error in
                if let result { cont.resume(returning: result) }
                else if let e = error as? ASWebAuthenticationSessionError, e.code == .canceledLogin { cont.resume(throwing: RemoteError.cancelled) }
                else { cont.resume(throwing: RemoteError.failed(error?.localizedDescription ?? "?")) }
            }
            s.presentationContextProvider = me
            s.prefersEphemeralWebBrowserSession = false
            me.session = s
            s.start()
        }
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
        }
    }
}
