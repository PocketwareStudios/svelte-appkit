import SvelteGoogleSignIn
import SvelteUIKit
import UIKit

/// The iOS demo: a screen whose content is the Svelte bundle (app.js, copied into the app by
/// project.yml). With the SELFTEST_DIR environment variable (simctl: SIMCTL_CHILD_SELFTEST_DIR),
/// runs the shared self-test, writes its results there and exits.
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
	func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
		PushNotifications.install()
		return true
	}

	func application(
		_ application: UIApplication,
		configurationForConnecting session: UISceneSession,
		options: UIScene.ConnectionOptions
	) -> UISceneConfiguration {
		let config = UISceneConfiguration(name: nil, sessionRole: session.role)
		config.delegateClass = SceneDelegate.self
		return config
	}
}

extension AppDelegate {
	// svelte-appkit/push: UIKit hands the APNs token to the app delegate (the demo has no push
	// entitlement, so these only run in an app that has one).
	func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
		PushNotifications.didRegister(deviceToken: deviceToken)
	}

	func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
		PushNotifications.didFail(error)
	}
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
	var window: UIWindow?
	private let host = SvelteHost()

	func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
		guard let windowScene = scene as? UIWindowScene else { return }
		let controller = UIViewController()
		controller.view = host.view
		let window = UIWindow(windowScene: windowScene)
		window.rootViewController = controller
		window.makeKeyAndVisible()
		self.window = window
		if let google = googleSignIn() { host.runtime.register(google) }

		guard let url = Bundle.main.url(forResource: "app", withExtension: "js"), (try? host.load(contentsOf: url)) != nil else {
			fatalError("app.js missing from the app bundle: build js/ first (ios/run.sh does)")
		}
		if let dir = ProcessInfo.processInfo.environment["SELFTEST_DIR"] {
			host.runSelfTest(in: window, dir: URL(fileURLWithPath: dir))
		}
	}
}

/// The google module (svelte-appkit/google): in the self-test, against tools/test-server.mjs's
/// stand-in for Google; otherwise with GOOGLE_CLIENT_ID from the environment, if set (an iOS OAuth
/// client ID from the Google Cloud console).
func googleSignIn() -> GoogleSignInModule? {
	let env = ProcessInfo.processInfo.environment
	if let server = env["SELFTEST_SERVER"] {
		var config = GoogleSignInModule.Configuration(
			clientId: "selftest.apps.googleusercontent.com", redirectURI: "dev.svelte-appkit.selftest:/oauth2redirect")
		config.authorizationEndpoint = URL(string: "\(server)/oauth/authorize")!
		config.tokenEndpoint = URL(string: "\(server)/oauth/token")!
		return GoogleSignInModule(configuration: config)
	}
	return env["GOOGLE_CLIENT_ID"].map { GoogleSignInModule(clientId: $0) }
}
