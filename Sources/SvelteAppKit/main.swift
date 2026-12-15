import AppKit
import SvelteNativeCore

/// Opens a window, loads the Svelte bundle (js/dist/app.js, copied into the package resources by
/// ./run.sh, or the file named by SVELTE_APPKIT_JS) and lets it build the window's content.
///
/// `--self-test <dir>`: renders, clicks through the demo programmatically, writes snapshots and
/// the view tree to <dir>, then quits (no screen-recording permission needed).
final class AppDelegate: NSObject, NSApplicationDelegate {
	private var window: NSWindow!
	private var tree: AppKitTree!
	private var runtime: JSRuntime!
	private var testDriver: AppKitTestDriver?

	func applicationDidFinishLaunching(_ notification: Notification) {
		window = NSWindow(
			contentRect: NSRect(x: 0, y: 0, width: 440, height: 560),
			styleMask: [.titled, .closable, .miniaturizable, .resizable],
			backing: .buffered, defer: false)
		window.title = "Svelte on AppKit"
		window.center()

		let root = BoxView()
		root.orientation = .vertical
		root.translatesAutoresizingMaskIntoConstraints = false
		let content = BackgroundView()
		content.addSubview(root)
		NSLayoutConstraint.activate([
			root.topAnchor.constraint(equalTo: content.topAnchor),
			root.leadingAnchor.constraint(equalTo: content.leadingAnchor),
			root.trailingAnchor.constraint(equalTo: content.trailingAnchor),
			root.bottomAnchor.constraint(equalTo: content.bottomAnchor) // fills the window: `grow` can use the height
		])
		window.contentView = content

		tree = AppKitTree(root: root)
		runtime = JSRuntime(tree: tree)
		tree.onEvent = { [unowned self] id, type, payload in runtime.dispatch(id: id, type: type, payload: payload) }

		guard let url = Self.bundleURL(), let script = try? String(contentsOf: url, encoding: .utf8) else {
			fatalError("app.js not found: run ./run.sh (or set SVELTE_APPKIT_JS)")
		}
		runtime.evaluate(script: script, url: url)

		window.makeKeyAndOrderFront(nil)
		NSApp.activate()

		let args = CommandLine.arguments
		if let i = args.firstIndex(of: "--self-test"), i + 1 < args.count {
			let driver = AppKitTestDriver(window: window, tree: tree)
			testDriver = driver
			SelfTestScript(driver: driver, dir: URL(fileURLWithPath: args[i + 1]), runtime: runtime).run()
		}
	}

	func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

	private static func bundleURL() -> URL? {
		if let path = ProcessInfo.processInfo.environment["SVELTE_APPKIT_JS"] {
			return URL(fileURLWithPath: path)
		}
		return Bundle.module.url(forResource: "app", withExtension: "js")
	}
}

/// Paints the window background itself, so snapshots (cacheDisplay) look like the window.
final class BackgroundView: NSView {
	override func draw(_ dirtyRect: NSRect) {
		NSColor.windowBackgroundColor.setFill()
		dirtyRect.fill()
	}
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
