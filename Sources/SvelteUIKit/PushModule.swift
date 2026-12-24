#if os(iOS)
import SvelteNativeCore
import UIKit
import UserNotifications

/// The built-in `push` native module on iOS (svelte-appkit/push): `register()` asks the user for
/// notification permission, registers with APNs and answers with `{ platform: 'apns', token }`
/// (the device token as hex, for your backend to send pushes to). A later token (APNs may change it)
/// arrives as the module's `token` event.
///
/// UIKit hands the token to the app delegate, so the app forwards it:
///
///     func application(_ app: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
///         PushNotifications.didRegister(deviceToken: token)
///     }
///     func application(_ app: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
///         PushNotifications.didFail(error)
///     }
///
/// The app needs the Push Notifications capability (the `aps-environment` entitlement), and a real
/// device (the Simulator gets no token unless it is a recent one with a configured Apple ID).
/// Errors (NativeModuleError.code): denied (the user said no), register (APNs refused: the message
/// has the reason, e.g. a missing entitlement).
public enum PushNotifications {
	/// Call from `application(_:didRegisterForRemoteNotificationsWithDeviceToken:)`.
	public static func didRegister(deviceToken: Data) {
		PushModule.current?.received(deviceToken.map { String(format: "%02x", $0) }.joined())
	}

	/// Call from `application(_:didFailToRegisterForRemoteNotificationsWithError:)`.
	public static func didFail(_ error: Error) {
		PushModule.current?.failed(error)
	}
}

final class PushModule: NativeModule {
	static weak var current: PushModule?

	let name = "push"
	private weak var host: ModuleHost?
	private var pending: [ModuleReply] = []
	private var token: String?

	func attach(to host: ModuleHost) {
		self.host = host
		Self.current = self
	}

	func call(_ method: String, args: [Any], reply: ModuleReply) {
		guard method == "register" else { return reply.reject("unknown-method", "the push module has no method \"\(method)\"") }
		pending.append(reply)
		guard pending.count == 1 else { return } // already registering: this call shares its answer
		UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { [weak self] granted, _ in
			DispatchQueue.main.async {
				guard granted else { return self?.fail("denied", "the user didn't allow notifications") ?? () }
				UIApplication.shared.registerForRemoteNotifications()
			}
		}
	}

	func received(_ token: String) {
		let changed = self.token != nil && self.token != token
		self.token = token
		let answer: [String: Any] = ["platform": "apns", "token": token]
		let replies = pending
		pending = []
		replies.forEach { $0.resolve(answer) }
		if changed { host?.emit("token", answer) }
	}

	func failed(_ error: Error) {
		fail("register", error.localizedDescription)
	}

	private func fail(_ code: String, _ message: String) {
		let replies = pending
		pending = []
		replies.forEach { $0.reject(code, message) }
	}
}
#endif
