import Foundation
import JavaScriptCore

/// What the self-test needs from a platform: drive its real controls and capture the screen.
public protocol SelfTestDriver: AnyObject {
	/// Taps/clicks the button with this title through the control's own action path.
	func click(_ title: String) -> Bool
	/// Makes `type`, `submit` and `inputValue` act on the input with this placeholder ("" = the
	/// first input, the default). False if there's none.
	func focus(_ placeholder: String) -> Bool
	/// Puts text in the input and fires its "text changed" path.
	func type(_ text: String) -> Bool
	/// Fires the input's Return/submit path.
	func submit() -> Bool
	/// The input's current text.
	func inputValue() -> String?
	/// The native view tree as text (NativeTree.describe()).
	func describeTree() -> String
	/// Writes a PNG of the window.
	func snapshot(to url: URL)
	/// Is a label whose text contains `text` entirely on screen (inside the window and not clipped
	/// by a scroll view)?
	func isFullyVisible(_ text: String) -> Bool
	/// The first scroll element's visible height and content height, in points.
	func scrollMetrics() -> (visible: Double, content: Double)?
	/// Scrolls the first scroll element to its end.
	func scrollToEnd() -> Bool
	/// Scrolls the first horizontal scroll element (`direction="row"`) to its end.
	func scrollRowToEnd() -> Bool
	/// Flips the first toggle the way a tap does (new state, then the control's action).
	func flipToggle() -> Bool
	/// Moves the first slider to `value` the way a drag does (continuous action); with `release`,
	/// ends the drag instead (the release action, at the current value).
	func slide(to value: Double?, release: Bool) -> Bool
	/// Picks `option` in the first select that offers it, the way the user does (the control's action).
	func pick(_ option: String) -> Bool
	/// Switches the app to the `dark` or `light` appearance, or back to the system's (`auto`).
	func setAppearance(_ name: String) -> Bool
	/// Puts the pointer over the button with this title, or a finger on it ("" = none).
	func hover(_ title: String) -> Bool
}

/// `value` for describe(): whole numbers without decimals.
public func formatSliderValue(_ value: Double) -> String {
	value == value.rounded() ? String(Int(value)) : String(format: "%.2f", value)
}

/// Runs the shared self-test (js/src/selftest.ts) against a platform's driver: installs
/// `__native.test(command, arg)`, which maps each command to the driver, then calls `__runSelfTest()`.
/// The script writes `<step>.png` through `snapshot` and ends with `finish`, which writes `tree.txt`
/// to `dir`, prints it and exits (0 when every check passed). SELFTEST_SERVER in the environment is
/// the address of tools/test-server.mjs for the network step.
public final class SelfTestScript {
	private let driver: SelfTestDriver
	private let dir: URL
	private let runtime: JSRuntime

	public init(driver: SelfTestDriver, dir: URL, runtime: JSRuntime) {
		self.driver = driver
		self.dir = dir
		self.runtime = runtime
	}

	public func run() {
		try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		// Holds self strongly: the hosts don't keep this object, and it lives until `finish` exits.
		let test: @convention(block) (String, JSValue) -> Any = { command, arg in
			self.handle(command, arg) ?? NSNull()
		}
		let context = runtime.context
		context.objectForKeyedSubscript("__native")?.setObject(test, forKeyedSubscript: "test" as NSString)
		runtime.register(SelfTestModule()) // the modules step's round trips
		// The network step's server (tools/test-server.mjs), started by the run scripts.
		var options: [String: Any] = ["platform": "apple"]
		if let server = ProcessInfo.processInfo.environment["SELFTEST_SERVER"] { options["server"] = server }
		context.objectForKeyedSubscript("__runSelfTest")?.call(withArguments: [options])
	}

	private func handle(_ command: String, _ arg: JSValue) -> Any? {
		let text = arg.toString() ?? ""
		switch command {
		case "click": return driver.click(text)
		case "focus": return driver.focus(text)
		case "type": return driver.type(text)
		case "submit": return driver.submit()
		case "inputValue": return driver.inputValue()
		case "tree": return driver.describeTree()
		case "visible": return driver.isFullyVisible(text)
		case "scrollToEnd": return driver.scrollToEnd()
		case "scrollRowToEnd": return driver.scrollRowToEnd()
		case "flipToggle": return driver.flipToggle()
		case "slide": return driver.slide(to: arg.toDouble(), release: false)
		case "release": return driver.slide(to: nil, release: true)
		case "pick": return driver.pick(text)
		case "appearance": return driver.setAppearance(text)
		case "hover": return driver.hover(text)
		case "scrollMetrics":
			guard let m = driver.scrollMetrics() else { return "" }
			return "{\"visible\":\(m.visible),\"content\":\(m.content)}"
		case "snapshot":
			driver.snapshot(to: dir.appendingPathComponent("\(text).png"))
			return true
		case "finish":
			try? text.write(to: dir.appendingPathComponent("tree.txt"), atomically: true, encoding: .utf8)
			print(text)
			fflush(stdout)
			// Leave the JS call first: exit on the next turn of the run loop.
			DispatchQueue.main.async { exit(text.hasSuffix("PASS\n") ? 0 : 1) }
			return true
		default:
			NSLog("self-test: unknown command \(command)")
			return nil
		}
	}
}

/// The modules step's module: `echo(value)` answers with its argument (later, on the main queue),
/// `emit(event, payload)` sends that event back and then answers, `fail(code)` rejects with it.
final class SelfTestModule: NativeModule {
	let name = "selftest"
	private weak var host: ModuleHost?

	func attach(to host: ModuleHost) {
		self.host = host
	}

	func call(_ method: String, args: [Any], reply: ModuleReply) {
		switch method {
		case "echo":
			reply.resolve(args.first)
		case "emit":
			host?.emit(args.first as? String ?? "", args.count > 1 ? args[1] : nil)
			reply.resolve()
		case "fail":
			reply.reject(args.first as? String ?? "failed", "failed on purpose")
		default:
			reply.reject("unknown-method", "selftest has no method \"\(method)\"")
		}
	}
}
