import Foundation
import JavaScriptCore

/// The host side of js/src/web.ts (fetch, WebSocket, localStorage) on macOS and iOS: URLSession for
/// HTTP and WebSockets, UserDefaults for storage. Only strings cross over; every callback into JS
/// (`__httpDone`, `__wsEvent`) happens on the main thread.
final class WebHost: NSObject, URLSessionWebSocketDelegate {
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
	private lazy var socketSession = URLSession(configuration: Self.configuration, delegate: self, delegateQueue: .main)
	private var sockets: [Int: URLSessionWebSocketTask] = [:]
	/// The code and reason JS asked for in close(), reported if the server doesn't send its own.
	private var closing: [Int: (code: Int, reason: String)] = [:]
	private static let storagePrefix = "svelte-appkit.localStorage."

	init(context: JSContext) {
		self.context = context
	}

	func install(on native: JSValue) {
		let http: @convention(block) (Int, String, String, String, String) -> Void = { [weak self] in
			self?.http(id: $0, method: $1, url: $2, headers: $3, body: $4)
		}
		let wsOpen: @convention(block) (Int, String, String) -> Void = { [weak self] in
			self?.wsOpen(id: $0, url: $1, protocols: $2)
		}
		let wsSend: @convention(block) (Int, String) -> Void = { [weak self] id, text in
			self?.sockets[id]?.send(.string(text)) { error in
				if let error { DispatchQueue.main.async { self?.socketFailed(id, error) } }
			}
		}
		let wsClose: @convention(block) (Int, Int, String) -> Void = { [weak self] id, code, reason in
			guard let self, let task = sockets[id] else { return }
			closing[id] = (code, reason)
			task.cancel(with: URLSessionWebSocketTask.CloseCode(rawValue: code) ?? .normalClosure, reason: reason.data(using: .utf8))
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

	private func http(id: Int, method: String, url: String, headers: String, body: String) {
		guard let target = URL(string: url), target.scheme != nil else {
			return DispatchQueue.main.async { self.callJS("__httpDone", [id, 0, "{}", "", "invalid URL: \(url)"]) }
		}
		var request = URLRequest(url: target)
		request.httpMethod = method
		if let fields = try? JSONSerialization.jsonObject(with: Data(headers.utf8)) as? [String: String] {
			for (name, value) in fields { request.setValue(value, forHTTPHeaderField: name) }
		}
		if !body.isEmpty { request.httpBody = Data(body.utf8) }

		httpSession.dataTask(with: request) { [weak self] data, response, error in
			let http = response as? HTTPURLResponse
			var fields: [String: String] = [:]
			for (name, value) in http?.allHeaderFields ?? [:] { fields["\(name)"] = "\(value)" }
			let headersJSON = (try? JSONSerialization.data(withJSONObject: fields)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
			let text = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
			let failure = error.map { $0.localizedDescription } ?? (http == nil ? "no HTTP response" : "")
			DispatchQueue.main.async {
				self?.callJS("__httpDone", [id, http?.statusCode ?? 0, headersJSON, failure.isEmpty ? text : "", failure])
			}
		}.resume()
	}

	// MARK: - WebSocket

	private func wsOpen(id: Int, url: String, protocols: String) {
		guard let target = URL(string: url), ["ws", "wss"].contains(target.scheme?.lowercased() ?? "") else {
			return DispatchQueue.main.async {
				self.callJS("__wsEvent", [id, "error", "invalid WebSocket URL: \(url)", 0])
				self.callJS("__wsEvent", [id, "close", "", 1006])
			}
		}
		let list = (try? JSONSerialization.jsonObject(with: Data(protocols.utf8)) as? [String]) ?? []
		let task = list.isEmpty ? socketSession.webSocketTask(with: target) : socketSession.webSocketTask(with: target, protocols: list)
		task.taskDescription = String(id)
		sockets[id] = task
		task.resume()
		receive(id, task)
	}

	private func receive(_ id: Int, _ task: URLSessionWebSocketTask) {
		task.receive { [weak self] result in
			DispatchQueue.main.async { [weak self] in
				guard let self, self.sockets[id] === task else { return }
				switch result {
				case .success(.string(let text)):
					self.callJS("__wsEvent", [id, "message", text, 0])
				case .success(.data(let data)):
					self.callJS("__wsEvent", [id, "message", String(decoding: data, as: UTF8.self), 0])
				case .success:
					break
				case .failure:
					return // the delegate reports the close or the error
				}
				self.receive(id, task)
			}
		}
	}

	private func socketFailed(_ id: Int, _ error: Error) {
		guard sockets[id] != nil else { return }
		callJS("__wsEvent", [id, "error", error.localizedDescription, 0])
		finish(id, code: 1006, reason: "")
	}

	/// Reports `close` once, and forgets the socket.
	private func finish(_ id: Int, code: Int, reason: String) {
		guard sockets.removeValue(forKey: id) != nil else { return }
		closing[id] = nil
		callJS("__wsEvent", [id, "close", reason, code])
	}

	private static func socketId(_ task: URLSessionTask) -> Int? {
		task.taskDescription.flatMap { Int($0) }
	}

	func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
		guard let id = Self.socketId(webSocketTask), sockets[id] === webSocketTask else { return }
		callJS("__wsEvent", [id, "open", "", 0])
	}

	func urlSession(
		_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
		didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?
	) {
		guard let id = Self.socketId(webSocketTask) else { return }
		finish(id, code: closeCode.rawValue, reason: reason.map { String(decoding: $0, as: UTF8.self) } ?? "")
	}

	func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
		guard let id = Self.socketId(task), sockets[id] != nil else { return }
		if let asked = closing[id] {
			finish(id, code: asked.code, reason: asked.reason) // closed by JS
		} else if let error {
			socketFailed(id, error)
		} else {
			let ws = task as? URLSessionWebSocketTask
			finish(id, code: ws.map { $0.closeCode == .invalid ? 1005 : $0.closeCode.rawValue } ?? 1005, reason: "")
		}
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
