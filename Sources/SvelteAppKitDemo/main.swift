import AppKit
import SvelteAppKit

/// The macOS demo: a window whose content is the Svelte bundle (js/dist/app.js, copied into the
/// package resources by ./run.sh, or the file named by SVELTE_APPKIT_JS).
///
/// `--self-test <dir>`: renders, clicks through the demo programmatically, writes snapshots and
/// the view tree to <dir>, then quits (no screen-recording permission needed).
final class AppDelegate: NSObject, NSApplicationDelegate {
	private var window: NSWindow!
	private let host = SvelteHost()

	func applicationDidFinishLaunching(_ notification: Notification) {
		window = NSWindow(
			contentRect: NSRect(x: 0, y: 0, width: 440, height: 560),
			styleMask: [.titled, .closable, .miniaturizable, .resizable],
			backing: .buffered, defer: false)
		window.title = "Svelte on AppKit"
		window.center()
		window.contentView = host.view

		guard let url = Self.bundleURL() else { fatalError("app.js not found: run ./run.sh (or set SVELTE_APPKIT_JS)") }
		do {
			try host.load(contentsOf: url)
		} catch {
			fatalError("can't read \(url.path): \(error)")
		}

		window.makeKeyAndOrderFront(nil)
		NSApp.activate()

		let args = CommandLine.arguments
		if let i = args.firstIndex(of: "--self-test"), i + 1 < args.count {
			host.runSelfTest(in: window, dir: URL(fileURLWithPath: args[i + 1]))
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

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
