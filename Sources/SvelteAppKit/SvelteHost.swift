#if os(macOS)
import AppKit
@_exported import SvelteNativeCore

/// Runs a svelte-appkit bundle (the script built by the `svelte-appkit/vite` plugin) and shows it in
/// an AppKit view. Put `view` in a window, then load the script:
///
///     let host = SvelteHost()
///     window.contentView = host.view
///     try host.load(contentsOf: Bundle.main.url(forResource: "app", withExtension: "js")!)
///
/// Keep the host alive as long as its view: it owns the JavaScript context.
public final class SvelteHost {
	/// The app's content. Fills its container (the root `box`, so `grow` can use the height) and
	/// paints the window background, so snapshots look like the window.
	public let view: NSView
	/// The JavaScriptCore context: to add your own globals before `load`.
	public let runtime: JSRuntime
	private let tree: AppKitTree
	private var testDriver: AppKitTestDriver?

	public init() {
		let root = BoxView()
		root.orientation = .vertical
		root.translatesAutoresizingMaskIntoConstraints = false
		let content = BackgroundView()
		content.addSubview(root)
		NSLayoutConstraint.activate([
			root.topAnchor.constraint(equalTo: content.topAnchor),
			root.leadingAnchor.constraint(equalTo: content.leadingAnchor),
			root.trailingAnchor.constraint(equalTo: content.trailingAnchor),
			root.bottomAnchor.constraint(equalTo: content.bottomAnchor)
		])
		view = content
		tree = AppKitTree(root: root)
		runtime = JSRuntime(tree: tree)
		runtime.presentationWindow = { [weak content] in content?.window }
		runtime.register(ScreenModule()) // svelte-appkit/device
		runtime.register(FilesModule()) // svelte-appkit/files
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
	public func runSelfTest(in window: NSWindow, dir: URL) {
		let driver = AppKitTestDriver(window: window, tree: tree)
		testDriver = driver
		SelfTestScript(driver: driver, dir: dir, runtime: runtime).run()
	}
}

/// Paints the window background itself, so snapshots (cacheDisplay) look like the window.
final class BackgroundView: NSView {
	override func draw(_ dirtyRect: NSRect) {
		NSColor.windowBackgroundColor.setFill()
		dirtyRect.fill()
	}
}
#endif
