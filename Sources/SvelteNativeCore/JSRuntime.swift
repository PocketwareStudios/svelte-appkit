import Foundation
import JavaScriptCore
import QuartzCore

/// Runs the Svelte bundle in JavaScriptCore (macOS and iOS alike) and gives it what a browser would: console, timers,
/// queueMicrotask, performance.now — plus the bridge to the native views (`__native.apply`) and the
/// primitives behind fetch, WebSocket and localStorage (WebHost) and the opt-in WebSocket server
/// (ServerHost) and service discovery (BrowseHost), and the registered native modules (Modules.swift).
///
/// Everything runs on the main thread. JavaScriptCore drains its microtask queue whenever a call
/// from Swift into JS returns, so Svelte's effects (and the renderer's batch) flush right after
/// each timer or event.
public final class JSRuntime {
	public let context: JSContext
	private let tree: NativeTree
	private var timers: [Int: Timer] = [:]
	private var nextTimerId = 1
	private var web: WebHost!
	private var server: ServerHost!
	private var browse: BrowseHost!
	var modules: ModuleRegistry!
	/// The window the app's view is in, for native modules that present UI (ModuleHost.window).
	/// SvelteHost sets it.
	public var presentationWindow: (() -> AnyObject?)?

	public init(tree: NativeTree) {
		self.tree = tree
		context = JSContext()!
		context.name = "SvelteAppKit"
		context.exceptionHandler = { _, exception in
			let message = exception?.toString() ?? "unknown error"
			let stack = exception?.objectForKeyedSubscript("stack")?.toString() ?? ""
			FileHandle.standardError.write("[js] \(message)\n\(stack)\n".data(using: .utf8)!)
		}
		web = WebHost(context: context)
		server = ServerHost(context: context)
		browse = BrowseHost(context: context)
		modules = ModuleRegistry(context: context)
		installConsole()
		installTimers()
		installBridge()
	}

	public func evaluate(script: String, url: URL) {
		context.evaluateScript(script, withSourceURL: url)
	}

	/// Calls `__dispatch(id, type, payload)`: an event from a native view.
	public func dispatch(id: Int, type: String, payload: [String: Any] = [:]) {
		context.objectForKeyedSubscript("__dispatch")?.call(withArguments: [id, type, payload])
	}

	// MARK: - Browser-like globals

	private func installConsole() {
		let console = JSValue(newObjectIn: context)!
		for level in ["log", "info", "debug", "warn", "error"] {
			let log: @convention(block) () -> Void = {
				let args = JSContext.currentArguments() as? [JSValue] ?? []
				let line = args.map { $0.isString ? $0.toString()! : Self.describe($0) }.joined(separator: " ")
				let stream = level == "warn" || level == "error" ? FileHandle.standardError : FileHandle.standardOutput
				stream.write("[js \(level)] \(line)\n".data(using: .utf8)!)
			}
			console.setObject(log, forKeyedSubscript: level as NSString)
		}
		context.setObject(console, forKeyedSubscript: "console" as NSString)
	}

	private static func describe(_ value: JSValue) -> String {
		if value.isObject, let json = value.context.objectForKeyedSubscript("JSON")?
			.invokeMethod("stringify", withArguments: [value]), json.isString {
			return json.toString()
		}
		return value.toString() ?? "undefined"
	}

	private func installTimers() {
		let setTimer: (JSValue, Double, Bool) -> Int = { [unowned self] callback, ms, repeats in
			let id = nextTimerId
			nextTimerId += 1
			let args = Array((JSContext.currentArguments() as? [JSValue] ?? []).dropFirst(2))
			let timer = Timer(timeInterval: max(ms, 0) / 1000, repeats: repeats) { [unowned self] _ in
				if !repeats { timers[id] = nil }
				callback.call(withArguments: args)
			}
			RunLoop.main.add(timer, forMode: .common)
			timers[id] = timer
			return id
		}
		let clear: @convention(block) (Int) -> Void = { [unowned self] id in
			timers.removeValue(forKey: id)?.invalidate()
		}
		let setTimeout: @convention(block) (JSValue, Double) -> Int = { setTimer($0, $1.isNaN ? 0 : $1, false) }
		let setInterval: @convention(block) (JSValue, Double) -> Int = { setTimer($0, $1.isNaN ? 0 : $1, true) }
		let now: @convention(block) () -> Double = { CACurrentMediaTime() * 1000 }

		context.setObject(setTimeout, forKeyedSubscript: "setTimeout" as NSString)
		context.setObject(setInterval, forKeyedSubscript: "setInterval" as NSString)
		context.setObject(clear, forKeyedSubscript: "clearTimeout" as NSString)
		context.setObject(clear, forKeyedSubscript: "clearInterval" as NSString)
		let performance = JSValue(newObjectIn: context)!
		performance.setObject(now, forKeyedSubscript: "now" as NSString)
		context.setObject(performance, forKeyedSubscript: "performance" as NSString)
		context.evaluateScript("""
			globalThis.queueMicrotask ??= (fn) => { Promise.resolve().then(fn); };
			globalThis.requestAnimationFrame ??= (fn) => setTimeout(() => fn(performance.now()), 16);
			globalThis.cancelAnimationFrame ??= (id) => clearTimeout(id);
			""")
	}

	private func installBridge() {
		let apply: @convention(block) (JSValue) -> Void = { [unowned self] ops in
			tree.apply(ops.toArray() as? [[Any]] ?? [])
		}
		let native = JSValue(newObjectIn: context)!
		native.setObject(apply, forKeyedSubscript: "apply" as NSString)
		native.setObject(tree.supportsStyles, forKeyedSubscript: "styles" as NSString)
		web.install(on: native) // http, wsOpen/wsSend/wsClose, storage: see js/src/web.ts
		server.install(on: native) // serverStart/serverSend/…: see svelte-appkit/server
		browse.install(on: native) // browseStart/browseStop: see svelte-appkit/discovery
		modules.install(on: native) // moduleCall/modules: see Modules.swift and svelte-appkit/modules
		context.setObject(native, forKeyedSubscript: "__native" as NSString)
	}
}
