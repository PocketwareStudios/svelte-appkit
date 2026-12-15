import SvelteNativeCore
import UIKit

/// Loads the Svelte bundle (app.js, copied into the app by project.yml) and lets it build the
/// screen. With the SELFTEST_DIR environment variable (simctl: SIMCTL_CHILD_SELFTEST_DIR), runs
/// the shared self-test, writes its results there and exits.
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
	private var tree: UIKitTree!
	private var runtime: JSRuntime!
	private var testDriver: UIKitTestDriver?

	func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
		guard let windowScene = scene as? UIWindowScene else { return }

		let controller = UIViewController()
		controller.view.backgroundColor = .systemBackground
		let root = UIStackView()
		root.axis = .vertical
		root.alignment = .fill
		root.translatesAutoresizingMaskIntoConstraints = false
		controller.view.addSubview(root)
		let guide = controller.view.safeAreaLayoutGuide
		NSLayoutConstraint.activate([
			root.topAnchor.constraint(equalTo: guide.topAnchor),
			root.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
			root.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
			root.bottomAnchor.constraint(equalTo: guide.bottomAnchor) // fills the screen: `grow` can use the height
		])

		let window = UIWindow(windowScene: windowScene)
		window.rootViewController = controller
		window.makeKeyAndVisible()
		self.window = window

		tree = UIKitTree(root: root)
		runtime = JSRuntime(tree: tree)
		tree.onEvent = { [unowned self] id, type, payload in runtime.dispatch(id: id, type: type, payload: payload) }

		guard let url = Bundle.main.url(forResource: "app", withExtension: "js"),
			  let script = try? String(contentsOf: url, encoding: .utf8) else {
			fatalError("app.js missing from the app bundle: build js/ first (ios/run.sh does)")
		}
		runtime.evaluate(script: script, url: url)

		if let dir = ProcessInfo.processInfo.environment["SELFTEST_DIR"] {
			let driver = UIKitTestDriver(window: window, tree: tree)
			testDriver = driver
			SelfTestScript(driver: driver, dir: URL(fileURLWithPath: dir), runtime: runtime).run()
		}
	}
}
