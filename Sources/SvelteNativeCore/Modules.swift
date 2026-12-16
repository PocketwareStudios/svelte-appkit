import Foundation
import JavaScriptCore

/// A native module: a named set of methods that JS calls through `svelte-appkit/modules`, and the
/// events it sends back. It's how an app or a separate package (SvelteGoogleSignIn, for one) adds
/// native features without touching the runtime. Register it on the host before or after `load`:
///
///     host.runtime.register(MyModule())
///
/// and call it from Svelte:
///
///     import { callNative, onNativeEvent } from 'svelte-appkit/modules';
///     const result = await callNative('my-module', 'doThing', { some: 'options' });
///
/// Arguments and results are JSON values (dictionaries, arrays, strings, numbers, booleans, NSNull):
/// they cross as JSON text, the same on every platform. Everything runs on the main thread.
public protocol NativeModule: AnyObject {
	/// The name JS calls it by, e.g. "google".
	var name: String { get }
	/// Called once, when registered: keep `host` (weakly is fine) to send events or find the window.
	func attach(to host: ModuleHost)
	/// Handles one call. Answer exactly once, now or later, with `reply`.
	func call(_ method: String, args: [Any], reply: ModuleReply)
}

extension NativeModule {
	public func attach(to host: ModuleHost) {}
}

/// The answer to one call: resolves or rejects the JS promise. Calling it twice does nothing.
public final class ModuleReply {
	private var send: ((Bool, Any?) -> Void)?

	init(send: @escaping (Bool, Any?) -> Void) {
		self.send = send
	}

	/// Resolves the promise with a JSON value (nil = undefined).
	public func resolve(_ value: Any? = nil) {
		send?(true, value)
		send = nil
	}

	/// Rejects the promise with a `NativeModuleError` whose `code` JS can test, e.g. "cancelled".
	public func reject(_ code: String, _ message: String) {
		send?(false, ["code": code, "message": message])
		send = nil
	}

	deinit {
		send?(false, ["code": "no-reply", "message": "the native module dropped the call without answering"])
	}
}

/// What a module gets from the runtime.
public final class ModuleHost {
	fileprivate weak var runtime: JSRuntime?
	fileprivate let module: String

	fileprivate init(runtime: JSRuntime, module: String) {
		self.runtime = runtime
		self.module = module
	}

	/// Sends `event` to the module's `onNativeEvent(module, event, …)` listeners in JS.
	public func emit(_ event: String, _ payload: Any? = nil) {
		runtime?.moduleEvent(module, event, payload)
	}

	/// The window the app is in (NSWindow or UIWindow), to present sheets and sign-in sessions from.
	public var window: AnyObject? { runtime?.presentationWindow?() }
}

/// The module registry behind `__native.moduleCall` / `__native.modules`.
///   JS → native: moduleCall(callId, module, method, argsJSON), modules() → JSON array of names
///   native → JS: __moduleReply(callId, ok, json), __moduleEvent(module, event, json)
final class ModuleRegistry {
	private weak var context: JSContext?
	private(set) var modules: [String: NativeModule] = [:]
	private var hosts: [String: ModuleHost] = [:] // so modules can hold theirs weakly

	init(context: JSContext) {
		self.context = context
	}

	func install(on native: JSValue) {
		let call: @convention(block) (Int, String, String, String) -> Void = { [weak self] in
			self?.call(id: $0, module: $1, method: $2, argsJSON: $3)
		}
		let names: @convention(block) () -> String = { [weak self] in
			Self.json(Array(self?.modules.keys ?? [String: NativeModule]().keys).sorted())
		}
		native.setObject(call, forKeyedSubscript: "moduleCall" as NSString)
		native.setObject(names, forKeyedSubscript: "modules" as NSString)
	}

	func add(_ module: NativeModule, runtime: JSRuntime) {
		let host = ModuleHost(runtime: runtime, module: module.name)
		modules[module.name] = module
		hosts[module.name] = host
		module.attach(to: host)
	}

	private func call(id: Int, module name: String, method: String, argsJSON: String) {
		let reply = ModuleReply { [weak self] ok, value in
			// Always answer on a later turn of the main queue: JS sees the same order whether the
			// module answers right away or after a network round trip.
			DispatchQueue.main.async {
				self?.context?.objectForKeyedSubscript("__moduleReply")?.call(withArguments: [id, ok, Self.json(value)])
			}
		}
		guard let module = modules[name] else {
			return reply.reject("unknown-module", "no native module named \"\(name)\" on this host")
		}
		let args = (try? JSONSerialization.jsonObject(with: Data(argsJSON.utf8), options: [.fragmentsAllowed])) as? [Any] ?? []
		module.call(method, args: args, reply: reply)
	}

	func event(_ module: String, _ event: String, _ payload: Any?) {
		context?.objectForKeyedSubscript("__moduleEvent")?.call(withArguments: [module, event, Self.json(payload)])
	}

	/// JSON text for a JSON value; "null" for nil or anything JSONSerialization can't write.
	static func json(_ value: Any?) -> String {
		guard let value, !(value is NSNull) else { return "null" }
		guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]) else { return "null" }
		return String(decoding: data, as: UTF8.self)
	}
}

extension JSRuntime {
	/// Makes `module` callable from JS under `module.name` (replacing one of the same name).
	public func register(_ module: NativeModule) {
		modules.add(module, runtime: self)
	}

	func moduleEvent(_ module: String, _ event: String, _ payload: Any?) {
		modules.event(module, event, payload)
	}
}
