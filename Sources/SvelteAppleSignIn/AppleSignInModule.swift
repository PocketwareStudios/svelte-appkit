import AuthenticationServices
import Foundation
import SvelteNativeCore

/// "Sign in with Apple" for macOS and iOS: the native side of `svelte-appkit/apple`. It shows the
/// system's sign-in sheet (ASAuthorizationAppleIDProvider) and answers with the identity token for
/// your backend to verify (signature, `aud` = the app's bundle ID, `nonce`).
///
///     host.runtime.register(AppleSignInModule())
///
/// The app needs the "Sign in with Apple" capability (the `com.apple.developer.applesignin`
/// entitlement). Apple gives the user's name and email only the first time they sign in to the app,
/// so keep them then; `user.email` is also in the identity token.
///
/// Errors (NativeModuleError.code): cancelled, busy, unavailable (no window), apple (Apple's error:
/// the message has it, e.g. a missing entitlement), credential (not an Apple ID credential).
public final class AppleSignInModule: NSObject, NativeModule, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
	public let name = "apple"
	private weak var host: ModuleHost?
	private var controller: ASAuthorizationController?
	private var pending: ModuleReply?

	public override init() { super.init() }

	public func attach(to host: ModuleHost) { self.host = host }

	public func call(_ method: String, args: [Any], reply: ModuleReply) {
		guard method == "signIn" else { return reply.reject("unknown-method", "the apple module has no method \"\(method)\"") }
		guard pending == nil else { return reply.reject("busy", "a sign-in is already in progress") }
		guard host?.window != nil else { return reply.reject("unavailable", "no window to present the sign-in from") }
		let options = args.first as? [String: Any]
		let request = ASAuthorizationAppleIDProvider().createRequest()
		let scopes = options?["scopes"] as? [String] ?? ["email", "fullName"]
		request.requestedScopes = scopes.compactMap { $0 == "email" ? .email : $0 == "fullName" ? .fullName : nil }
		request.nonce = options?["nonce"] as? String
		let controller = ASAuthorizationController(authorizationRequests: [request])
		controller.delegate = self
		controller.presentationContextProvider = self
		self.controller = controller
		pending = reply
		controller.performRequests()
	}

	public func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
		host!.window as! ASPresentationAnchor
	}

	public func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
		let reply = pending
		finish()
		guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
			  let token = credential.identityToken.flatMap({ String(data: $0, encoding: .utf8) }) else {
			return reply?.reject("credential", "Apple answered with something that isn't an Apple ID credential")
				?? ()
		}
		var user: [String: Any] = ["id": credential.user]
		if let email = credential.email { user["email"] = email }
		if let name = credential.fullName {
			if let given = name.givenName { user["givenName"] = given }
			if let family = name.familyName { user["familyName"] = family }
		}
		var result: [String: Any] = ["idToken": token, "user": user]
		if let code = credential.authorizationCode.flatMap({ String(data: $0, encoding: .utf8) }) { result["authorizationCode"] = code }
		reply?.resolve(result)
	}

	public func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
		let reply = pending
		finish()
		if (error as? ASAuthorizationError)?.code == .canceled { return reply?.reject("cancelled", "the user closed the sign-in") ?? () }
		reply?.reject("apple", error.localizedDescription)
	}

	private func finish() {
		pending = nil
		controller = nil
	}
}
