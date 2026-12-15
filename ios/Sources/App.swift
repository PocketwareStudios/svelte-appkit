import SvelteUIKit
import UIKit

/// The iOS demo: a screen whose content is the Svelte bundle (app.js, copied into the app by
/// project.yml). With the SELFTEST_DIR environment variable (simctl: SIMCTL_CHILD_SELFTEST_DIR),
/// runs the shared self-test, writes its results there and exits.
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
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

		guard let url = Bundle.main.url(forResource: "app", withExtension: "js"), (try? host.load(contentsOf: url)) != nil else {
			fatalError("app.js missing from the app bundle: build js/ first (ios/run.sh does)")
		}
		if let dir = ProcessInfo.processInfo.environment["SELFTEST_DIR"] {
			host.runSelfTest(in: window, dir: URL(fileURLWithPath: dir))
		}
	}
}
