import Foundation
import JavaScriptCore

/// The host side of js/src/web.ts (fetch, WebSocket, localStorage) on macOS and iOS: URLSession for
/// HTTP, Network.framework for WebSockets (SocketClient.swift), UserDefaults for storage. Only
/// strings cross over; every callback into JS (`__httpDone`, `__wsEvent`) happens on the main thread.
final class WebHost {
	private weak var context: JSContext?
	/// No cookies, as on Android (OkHttp keeps none): a native app sends its own tokens. URLSession's
	/// shared cookie store would otherwise replay a server's Set-Cookie on every later request.
	private static let configuration: URLSessionConfiguration = {
		let config = URLSessionConfiguration.default
		config.httpCookieStorage = nil
		config.httpShouldSetCookies = false
		config.httpCookieAcceptPolicy = .never
		return config
	}()
	private let httpSession = URLSession(configuration: WebHost.configuration)
	private let sockets: SocketClient
	private static let storagePrefix = "svelte-appkit.localStorage."

	init(context: JSContext) {
		self.context = context
		sockets = SocketClient(context: context)
	}

	func install(on native: JSValue) {
		let http: @convention(block) (Int, String, String, String, String, String) -> Void = { [weak self] in
			self?.http(id: $0, method: $1, url: $2, headers: $3, body: $4, bodyEncoding: $5)
		}
		let wsOpen: @convention(block) (Int, String, String) -> Void = { [weak self] in
			self?.sockets.open(id: $0, url: $1, protocols: $2)
		}
		let wsSend: @convention(block) (Int, String) -> Void = { [weak self] in self?.sockets.send(id: $0, text: $1) }
		let wsClose: @convention(block) (Int, Int, String) -> Void = { [weak self] in
			self?.sockets.close(id: $0, code: $1, reason: $2)
		}
		let storage: @convention(block) (String, String, String) -> Any = { op, key, value in
			Self.storage(op: op, key: key, value: value) ?? NSNull()
		}
		native.setObject(http, forKeyedSubscript: "http" as NSString)
		native.setObject(wsOpen, forKeyedSubscript: "wsOpen" as NSString)
		native.setObject(wsSend, forKeyedSubscript: "wsSend" as NSString)
		native.setObject(wsClose, forKeyedSubscript: "wsClose" as NSString)
		native.setObject(storage, forKeyedSubscript: "storage" as NSString)
	}

	private func callJS(_ function: String, _ args: [Any]) {
		context?.objectForKeyedSubscript(function)?.call(withArguments: args)
	}

	// MARK: - HTTP

	/// A body that isn't valid UTF-8 goes to JS as base64 (`encoding`), so binary data survives the
	/// string bridge; so does a request body JS sent as base64.
	private func http(id: Int, method: String, url: String, headers: String, body: String, bodyEncoding: String) {
		guard let target = URL(string: url), target.scheme != nil else {
			return DispatchQueue.main.async { self.callJS("__httpDone", [id, 0, "{}", "", "invalid URL: \(url)", ""]) }
		}
		var request = URLRequest(url: target)
		request.httpMethod = method
		if let fields = try? JSONSerialization.jsonObject(with: Data(headers.utf8)) as? [String: String] {
			for (name, value) in fields { request.setValue(value, forHTTPHeaderField: name) }
		}
		if bodyEncoding == "base64" { request.httpBody = Data(base64Encoded: body) }
		else if !body.isEmpty { request.httpBody = Data(body.utf8) }

		httpSession.dataTask(with: request) { [weak self] data, response, error in
			let http = response as? HTTPURLResponse
			var fields: [String: String] = [:]
			for (name, value) in http?.allHeaderFields ?? [:] { fields["\(name)"] = "\(value)" }
			let headersJSON = (try? JSONSerialization.data(withJSONObject: fields)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
			let bytes = data ?? Data()
			let decoded = String(data: bytes, encoding: .utf8)
			let text = decoded ?? bytes.base64EncodedString()
			let encoding = decoded == nil ? "base64" : ""
			let failure = error.map { $0.localizedDescription } ?? (http == nil ? "no HTTP response" : "")
			DispatchQueue.main.async {
				self?.callJS("__httpDone", [id, http?.statusCode ?? 0, headersJSON, failure.isEmpty ? text : "", failure, failure.isEmpty ? encoding : ""])
			}
		}.resume()
	}

	// MARK: - localStorage

	private static func storage(op: String, key: String, value: String) -> String? {
		let defaults = UserDefaults.standard
		switch op {
		case "get": return defaults.string(forKey: storagePrefix + key)
		case "set": defaults.set(value, forKey: storagePrefix + key)
		case "remove": defaults.removeObject(forKey: storagePrefix + key)
		case "clear": for key in storageKeys() { defaults.removeObject(forKey: storagePrefix + key) }
		case "keys":
			let data = (try? JSONSerialization.data(withJSONObject: storageKeys().sorted())) ?? Data("[]".utf8)
			return String(data: data, encoding: .utf8)
		default: break
		}
		return nil
	}

	private static func storageKeys() -> [String] {
		UserDefaults.standard.dictionaryRepresentation().keys
			.filter { $0.hasPrefix(storagePrefix) }
			.map { String($0.dropFirst(storagePrefix.count)) }
	}
}
