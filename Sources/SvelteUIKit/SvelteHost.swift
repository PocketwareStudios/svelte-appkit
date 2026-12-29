#if os(iOS)
import UIKit
@_exported import SvelteNativeCore

/// The host's view: says when its size changes (the phone was turned).
private final class ContentView: UIView {
	var onSize: ((CGSize) -> Void)?
	private var last = CGSize.zero

	override func layoutSubviews() {
		super.layoutSubviews()
		guard bounds.size != last else { return }
		last = bounds.size
		// Later: JS must not change the views in the middle of their layout
		DispatchQueue.main.async { [weak self] in self.map { $0.onSize?($0.bounds.size) } }
	}
}

/// Runs a svelte-appkit bundle (the script built by the `svelte-appkit/vite` plugin) and shows it in
/// a UIKit view. Use `view` as a view controller's view (or embed it), then load the script:
///
///     let host = SvelteHost()
///     controller.view = host.view
///     try host.load(contentsOf: Bundle.main.url(forResource: "app", withExtension: "js")!)
///
/// Keep the host alive as long as its view: it owns the JavaScript context.
public final class SvelteHost {
	/// The app's content: the root `box` fills the view's safe area, above the keyboard, so `grow` can use the height.
	public let view: UIView
	/// The JavaScriptCore context: to add your own globals before `load`.
	public let runtime: JSRuntime
	private let tree: UIKitTree
	private var testDriver: UIKitTestDriver?

	public init() {
		let content = ContentView()
		content.backgroundColor = .systemBackground
		let root = BoxView()
		root.translatesAutoresizingMaskIntoConstraints = false
		content.addSubview(root)
		let guide = content.safeAreaLayoutGuide
		NSLayoutConstraint.activate([
			root.topAnchor.constraint(equalTo: guide.topAnchor),
			root.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
			root.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
			// The keyboard's top while it shows, else the safe area's bottom
			root.bottomAnchor.constraint(equalTo: content.keyboardLayoutGuide.topAnchor)
		])
		view = content
		tree = UIKitTree(root: root)
		runtime = JSRuntime(tree: tree)
		runtime.presentationWindow = { [weak content] in content?.window }
		let screen = ScreenModule()
		runtime.register(screen) // svelte-appkit/device
		content.onSize = { [weak screen] in screen?.sized($0) }
		runtime.register(FilesModule()) // svelte-appkit/files
		runtime.register(PushModule()) // svelte-appkit/push
		tree.onEvent = { [unowned runtime] id, type, payload in runtime.dispatch(id: id, type: type, payload: payload) }
	}

	/// Evaluates the bundle: it mounts the app and builds the views.
	public func load(script: String, url: URL) {
		runtime.evaluate(script: script, url: url)
	}

	public func load(contentsOf url: URL) throws {
		load(script: try String(contentsOf: url, encoding: .utf8), url: url)
	}

	/// Runs the bundle's self-test (`__runSelfTest`, see the repo's js/src/selftest.ts) with the real
	/// controls in `window`, writes its snapshots and `tree.txt` to `dir`, then exits the process
	/// (0 when every check passed).
	public func runSelfTest(in window: UIWindow, dir: URL) {
		let driver = UIKitTestDriver(window: window, tree: tree)
		testDriver = driver
		SelfTestScript(driver: driver, dir: dir, runtime: runtime).run()
	}
}
#endif
