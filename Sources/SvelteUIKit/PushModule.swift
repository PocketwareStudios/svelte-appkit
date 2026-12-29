#if os(iOS)
import SvelteNativeCore
import UIKit
import UserNotifications

/// The built-in `push` native module on iOS (svelte-appkit/push): `register()` asks the user for
/// notification permission, registers with APNs and answers with `{ platform: 'apns', token, app, sandbox }`:
/// the device token as hex, for your backend to send pushes to; the bundle ID, which is the push's topic;
/// and whether the token belongs to APNs's sandbox (a build run from Xcode) or to production (TestFlight,
/// the App Store). A later token (APNs may change it) arrives as the module's `token` event.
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
/// Taps: when the user taps a notification, the module's `tap` event carries the notification's custom
/// keys (everything but `aps`, string values only) as `{ kind: "chat_message", groupId: "…" }`, and
/// `launch()` returns the one that started the app (once; null if none did). To not miss a tap that
/// launches the app, install the notification delegate as early as possible:
///
///     func application(_ app: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
///         PushNotifications.install()
///         return true
///     }
///
/// (The module installs it itself when it is registered, which is late for a cold launch.) A
/// notification arriving while the app is open is not shown: the app already knows what happened.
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

	/// Call from `application(_:didFinishLaunchingWithOptions:)`: starts listening for notification taps
	/// (the push module's `tap` event and `launch()`), so a tap that launches the app isn't missed.
	public static func install() {
		PushTaps.shared.install()
	}
}

/// Receives the user's notification taps and hands them to the push module: held until JS asks with
/// `launch()` (a tap that started the app), sent as the `tap` event after that.
final class PushTaps: NSObject, UNUserNotificationCenterDelegate {
	static let shared = PushTaps()
	private var launch: [String: Any]?
	private var jsAsked = false

	func install() {
		UNUserNotificationCenter.current().delegate = self
	}

	/// JS called `launch()`: the tap that started the app, if any; taps from now on are events.
	func takeLaunch() -> [String: Any]? {
		jsAsked = true
		defer { launch = nil }
		return launch
	}

	/// The notification's custom keys with string values (APNs `aps` is the system's).
	static func payload(_ userInfo: [AnyHashable: Any]) -> [String: Any] {
		var out: [String: Any] = [:]
		for (key, value) in userInfo {
			if let key = key as? String, key != "aps", let value = value as? String { out[key] = value }
		}
		return out
	}

	func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
		let data = Self.payload(response.notification.request.content.userInfo)
		DispatchQueue.main.async {
			if response.actionIdentifier == UNNotificationDefaultActionIdentifier, !data.isEmpty {
				if self.jsAsked, let module = PushModule.current { module.emitTap(data) } else { self.launch = data }
			}
			completionHandler()
		}
	}

	func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
		completionHandler([]) // the app is open: it already shows what arrived
	}
}

final class PushModule: NativeModule {
	static weak var current: PushModule?

	let name = "push"
	private weak var host: ModuleHost?
	private var pending: [ModuleReply] = []
	private var token: String?

	/// The entitlement can't be read directly, but the provisioning profile a development build carries says it. TestFlight and
	/// App Store apps carry none, or one for production.
	static let sandbox: Bool = {
		guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"), let file = try? Data(contentsOf: url) else { return false }
		return isSandbox(profile: file)
	}()

	/// `profile`: a signed file with a plist inside.
	static func isSandbox(profile: Data) -> Bool {
		guard let start = profile.range(of: Data("<?xml".utf8)), let end = profile.range(of: Data("</plist>".utf8), in: start.lowerBound..<profile.endIndex),
			let plist = try? PropertyListSerialization.propertyList(from: profile[start.lowerBound..<end.upperBound], format: nil) as? [String: Any],
			let entitlements = plist["Entitlements"] as? [String: Any]
		else { return false }
		return entitlements["aps-environment"] as? String == "development"
	}

	func attach(to host: ModuleHost) {
		self.host = host
		Self.current = self
		if UNUserNotificationCenter.current().delegate == nil { PushTaps.shared.install() }
	}

	func emitTap(_ data: [String: Any]) {
		host?.emit("tap", data)
	}

	func call(_ method: String, args: [Any], reply: ModuleReply) {
		if method == "launch" { return reply.resolve(PushTaps.shared.takeLaunch()) }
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
		let answer: [String: Any] = ["platform": "apns", "token": token, "app": Bundle.main.bundleIdentifier ?? "", "sandbox": Self.sandbox]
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
