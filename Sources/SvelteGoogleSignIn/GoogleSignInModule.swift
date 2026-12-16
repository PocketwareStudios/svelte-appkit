import AuthenticationServices
import CryptoKit
import Foundation
import SvelteNativeCore

/// "Sign in with Google" for macOS and iOS: the native side of `svelte-appkit/google`. No Google SDK:
/// it runs OAuth 2.0 with PKCE in an ASWebAuthenticationSession (the system's sign-in sheet, which
/// shares Safari's Google session unless `ephemeral`), then trades the code for tokens.
///
///     host.runtime.register(GoogleSignInModule(clientId: "1234-abc.apps.googleusercontent.com"))
///
/// The client ID is an **iOS** OAuth client from the Google Cloud console (it serves macOS too).
/// Its redirect, `com.googleusercontent.apps.1234-abc:/oauth2redirect`, is caught by the session
/// itself: no URL type needed in the Info.plist.
///
/// The ID token it returns is for your backend: verify it there (signature, `aud` = this client ID)
/// before trusting the user's identity. The `user` fields are read from it without checking.
///
/// Errors (NativeModuleError.code): cancelled, busy, config, network, google (Google said no:
/// the message has its error), state (the answer was not for this sign-in).
public final class GoogleSignInModule: NativeModule {
	public struct Configuration {
		public var clientId: String
		/// Where Google sends the user back. Default: the iOS client's reversed-ID scheme.
		public var redirectURI: String
		public var authorizationEndpoint = URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!
		public var tokenEndpoint = URL(string: "https://oauth2.googleapis.com/token")!

		public init(clientId: String, redirectURI: String? = nil) {
			self.clientId = clientId
			let prefix = clientId.replacingOccurrences(of: ".apps.googleusercontent.com", with: "")
			self.redirectURI = redirectURI ?? "com.googleusercontent.apps.\(prefix):/oauth2redirect"
		}
	}

	public let name = "google"
	public var configuration: Configuration
	private weak var host: ModuleHost?
	private var session: ASWebAuthenticationSession?
	private let anchor = Anchor()

	public init(configuration: Configuration) {
		self.configuration = configuration
	}

	public convenience init(clientId: String) {
		self.init(configuration: Configuration(clientId: clientId))
	}

	public func attach(to host: ModuleHost) {
		self.host = host
		anchor.host = host
	}

	public func call(_ method: String, args: [Any], reply: ModuleReply) {
		switch method {
		case "signIn":
			signIn(args.first as? [String: Any] ?? [:], reply: reply)
		case "cancel":
			session?.cancel()
			reply.resolve()
		default:
			reply.reject("unknown-method", "google has no method \"\(method)\"")
		}
	}

	// MARK: - Sign-in

	private func signIn(_ options: [String: Any], reply: ModuleReply) {
		guard session == nil else { return reply.reject("busy", "a Google sign-in is already open") }
		let config = configuration
		guard let scheme = URL(string: config.redirectURI)?.scheme, !config.clientId.isEmpty else {
			return reply.reject("config", "no client ID, or a redirect URI without a scheme")
		}
		let scopes = options["scopes"] as? [String] ?? ["openid", "email", "profile"]
		let verifier = Self.randomString()
		let state = Self.randomString()

		var components = URLComponents(url: config.authorizationEndpoint, resolvingAgainstBaseURL: false)!
		var query = [
			URLQueryItem(name: "client_id", value: config.clientId),
			URLQueryItem(name: "redirect_uri", value: config.redirectURI),
			URLQueryItem(name: "response_type", value: "code"),
			URLQueryItem(name: "scope", value: scopes.joined(separator: " ")),
			URLQueryItem(name: "code_challenge", value: Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))),
			URLQueryItem(name: "code_challenge_method", value: "S256"),
			URLQueryItem(name: "state", value: state)
		]
		for key in ["login_hint", "nonce", "prompt", "hd"] {
			let option = key == "login_hint" ? "loginHint" : key
			if let value = options[option] as? String { query.append(URLQueryItem(name: key, value: value)) }
		}
		components.queryItems = (components.queryItems ?? []) + query

		let session = ASWebAuthenticationSession(url: components.url!, callbackURLScheme: scheme) { [weak self] url, error in
			DispatchQueue.main.async {
				self?.session = nil
				if let error {
					let cancelled = (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
					return reply.reject(cancelled ? "cancelled" : "session", error.localizedDescription)
				}
				let items = URLComponents(url: url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
				let value = { (name: String) in items.first { $0.name == name }?.value }
				if let failure = value("error") {
					return reply.reject(failure == "access_denied" ? "cancelled" : "google", failure)
				}
				guard value("state") == state else { return reply.reject("state", "the answer was not for this sign-in") }
				guard let code = value("code") else { return reply.reject("google", "no code in the answer") }
				self?.exchange(code: code, verifier: verifier, config: config, reply: reply)
			}
		}
		session.presentationContextProvider = anchor
		session.prefersEphemeralWebBrowserSession = options["ephemeral"] as? Bool ?? false
		self.session = session
		if !session.start() {
			self.session = nil
			reply.reject("session", "the sign-in sheet didn't open (no window?)")
		}
	}

	/// Trades the authorization code for tokens (a public client: the PKCE verifier, no secret).
	private func exchange(code: String, verifier: String, config: Configuration, reply: ModuleReply) {
		var request = URLRequest(url: config.tokenEndpoint)
		request.httpMethod = "POST"
		request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
		var form = URLComponents()
		form.queryItems = [
			URLQueryItem(name: "grant_type", value: "authorization_code"),
			URLQueryItem(name: "code", value: code),
			URLQueryItem(name: "code_verifier", value: verifier),
			URLQueryItem(name: "client_id", value: config.clientId),
			URLQueryItem(name: "redirect_uri", value: config.redirectURI)
		]
		// URLComponents leaves "+" alone, but a form body reads it as a space.
		request.httpBody = Data((form.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)

		URLSession.shared.dataTask(with: request) { data, _, error in
			DispatchQueue.main.async {
				if let error { return reply.reject("network", error.localizedDescription) }
				let json = (try? JSONSerialization.jsonObject(with: data ?? Data())) as? [String: Any] ?? [:]
				if let failure = json["error"] as? String {
					return reply.reject("google", [failure, json["error_description"] as? String].compactMap { $0 }.joined(separator: ": "))
				}
				guard let idToken = json["id_token"] as? String else {
					return reply.reject("google", "no ID token in the answer (is \"openid\" in the scopes?)")
				}
				var result: [String: Any] = ["idToken": idToken, "user": Self.user(from: idToken)]
				for (from, to) in [("access_token", "accessToken"), ("refresh_token", "refreshToken"), ("expires_in", "expiresIn"), ("scope", "scope")] {
					if let value = json[from] { result[to] = value }
				}
				reply.resolve(result)
			}
		}.resume()
	}

	// MARK: - Helpers

	/// The ID token's claims that describe the user. Not verified: that's the backend's job.
	static func user(from idToken: String) -> [String: Any] {
		let parts = idToken.split(separator: ".")
		guard parts.count >= 2 else { return [:] }
		var base64 = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
		base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
		guard let data = Data(base64Encoded: base64),
			let claims = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
		else { return [:] }
		var user: [String: Any] = [:]
		for (from, to) in [("sub", "id"), ("email", "email"), ("email_verified", "emailVerified"), ("name", "name"),
			("given_name", "givenName"), ("family_name", "familyName"), ("picture", "picture")] {
			if let value = claims[from] { user[to] = value }
		}
		return user
	}

	static func randomString() -> String {
		var bytes = [UInt8](repeating: 0, count: 32)
		_ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
		return base64URL(Data(bytes))
	}

	static func base64URL(_ data: Data) -> String {
		data.base64EncodedString()
			.replacingOccurrences(of: "+", with: "-")
			.replacingOccurrences(of: "/", with: "_")
			.replacingOccurrences(of: "=", with: "")
	}

	/// Shows the sheet over the app's window.
	private final class Anchor: NSObject, ASWebAuthenticationPresentationContextProviding {
		weak var host: ModuleHost?

		func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
			host?.window as? ASPresentationAnchor ?? ASPresentationAnchor()
		}
	}
}
