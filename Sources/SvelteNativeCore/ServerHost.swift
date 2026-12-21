import Foundation
import JavaScriptCore
import Network

/// The host side of packages/svelte-appkit/src/server.ts on macOS and iOS: a WebSocket server on
/// Network.framework (NWListener + NWProtocolWebSocket), advertised over Bonjour when asked. Only
/// strings cross over. Everything runs on the main queue, so every `__serverEvent` call into JS
/// happens on the main thread, like the timers and the rest of the bridge.
///
///   __serverEvent(serverId, connId, type, data, code)
///     listening  data = {"port":3777,"addresses":["192.168.2.1"]}
///     error      data = message (connId 0: the listener failed, and a `close` follows;
///                code 1 = the port is already in use)
///     close      connId 0: the server stopped
///     connection data = remote address
///     message    data = text
///     pong
///     close      code = close code, data = reason
final class ServerHost {
	private weak var context: JSContext?
	private var listeners: [Int: NWListener] = [:]
	private var connections: [Int: (server: Int, connection: NWConnection)] = [:]
	private var nextConnection = 1

	init(context: JSContext) {
		self.context = context
	}

	func install(on native: JSValue) {
		let start: @convention(block) (Int, Int, Int, String, String) -> Void = { [weak self] in
			self?.start(id: $0, port: $1, maxPayload: $2, serviceType: $3, serviceName: $4)
		}
		let stop: @convention(block) (Int) -> Void = { [weak self] in self?.stop(id: $0) }
		let send: @convention(block) (Int, String) -> Void = { [weak self] in self?.send(conn: $0, text: $1) }
		let close: @convention(block) (Int, Int, String) -> Void = { [weak self] in
			self?.close(conn: $0, code: $1, reason: $2)
		}
		let ping: @convention(block) (Int) -> Void = { [weak self] in self?.ping(conn: $0) }
		let terminate: @convention(block) (Int) -> Void = { [weak self] in
			self?.finish($0, code: 1006, reason: "", cancel: true)
		}
		native.setObject(start, forKeyedSubscript: "serverStart" as NSString)
		native.setObject(stop, forKeyedSubscript: "serverStop" as NSString)
		native.setObject(send, forKeyedSubscript: "serverSend" as NSString)
		native.setObject(close, forKeyedSubscript: "serverClose" as NSString)
		native.setObject(ping, forKeyedSubscript: "serverPing" as NSString)
		native.setObject(terminate, forKeyedSubscript: "serverTerminate" as NSString)
	}

	private func emit(_ server: Int, _ conn: Int, _ type: String, _ data: String = "", _ code: Int = 0) {
		context?.objectForKeyedSubscript("__serverEvent")?.call(withArguments: [server, conn, type, data, code])
	}

	// MARK: - Listener

	private func start(id: Int, port: Int, maxPayload: Int, serviceType: String, serviceName: String) {
		let options = NWProtocolWebSocket.Options()
		options.autoReplyPing = true
		if maxPayload > 0 { options.maximumMessageSize = maxPayload }
		let parameters = NWParameters.tcp
		parameters.allowLocalEndpointReuse = true
		parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)

		let listener: NWListener
		do {
			guard (0...65535).contains(port), let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
				throw NWError.posix(.EINVAL)
			}
			listener = try NWListener(using: parameters, on: nwPort)
		} catch {
			return DispatchQueue.main.async {
				self.emitListenError(id, port, error)
				self.emit(id, 0, "close")
			}
		}
		if !serviceType.isEmpty {
			listener.service = NWListener.Service(name: serviceName.isEmpty ? nil : serviceName, type: serviceType)
		}
		listener.stateUpdateHandler = { [weak self, weak listener] state in
			guard let self, let listener, self.listeners[id] === listener else { return }
			switch state {
			case .ready:
				let info: [String: Any] = ["port": Int(listener.port?.rawValue ?? 0), "addresses": Self.localAddresses()]
				let json = (try? JSONSerialization.data(withJSONObject: info)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
				self.emit(id, 0, "listening", json)
			case .failed(let error):
				self.emitListenError(id, port, error)
				self.stop(id: id)
			default:
				break
			}
		}
		listener.newConnectionHandler = { [weak self] connection in self?.accept(connection, server: id) }
		listeners[id] = listener
		listener.start(queue: .main)
	}

	private func emitListenError(_ id: Int, _ port: Int, _ error: Error) {
		var inUse = false
		if case .posix(.EADDRINUSE)? = error as? NWError { inUse = true }
		emit(id, 0, "error", "cannot listen on port \(port): \(inUse ? "Address already in use" : "\(error)")", inUse ? 1 : 0)
	}

	private func stop(id: Int) {
		guard let listener = listeners.removeValue(forKey: id) else { return }
		listener.cancel()
		for (conn, entry) in connections where entry.server == id {
			close(conn: conn, code: 1001, reason: "server stopped") // a close frame, then cancel
		}
		emit(id, 0, "close")
	}

	// MARK: - Connections

	private func accept(_ connection: NWConnection, server: Int) {
		let conn = nextConnection
		nextConnection += 1
		connections[conn] = (server, connection)
		connection.stateUpdateHandler = { [weak self] state in
			guard let self else { return }
			switch state {
			case .ready:
				self.emit(server, conn, "connection", Self.describe(connection.endpoint))
				self.receive(conn, connection)
			case .failed(let error):
				// As in SocketClient: a close frame that came with the end may still be on its way to
				// receive; let it be handled first (finish runs once).
				DispatchQueue.main.async {
					guard self.connections[conn] != nil else { return }
					self.emit(server, conn, "error", "\(error)")
					self.finish(conn, code: 1006, reason: "", cancel: true)
				}
			case .cancelled:
				DispatchQueue.main.async { self.finish(conn, code: 1006, reason: "", cancel: false) }
			default:
				break
			}
		}
		connection.start(queue: .main)
	}

	private func receive(_ conn: Int, _ connection: NWConnection) {
		connection.receiveMessage { [weak self] content, context, _, error in
			guard let self else { return }
			// Closed by us (close()): this is the client's answering close frame, or the end. Drop it.
			guard self.connections[conn]?.connection === connection else { return connection.cancel() }
			let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
			let text = content.map { String(decoding: $0, as: UTF8.self) } ?? ""
			// The close frame first: it can arrive together with the error of the connection ending.
			if metadata?.opcode == .close {
				// Answer the client's close frame with the same code, then report it.
				let code = metadata.map { Self.number($0.closeCode) } ?? 1005
				if error == nil { self.sendClose(connection, code: code, reason: "", thenCancel: true) }
				return self.finish(conn, code: code, reason: text, cancel: error != nil)
			}
			if let error {
				// No close frame: the client vanished (or the system reports the close this way).
				FileHandle.standardError.write(Data("[server] connection \(conn) ended without a close frame: \(error)\n".utf8))
				return self.finish(conn, code: 1006, reason: "", cancel: true)
			}
			if metadata?.opcode == .text || metadata?.opcode == .binary {
				self.emit(self.connections[conn]!.server, conn, "message", text)
			}
			self.receive(conn, connection)
		}
	}

	private func send(conn: Int, text: String) {
		guard let connection = connections[conn]?.connection else { return }
		let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
		let context = NWConnection.ContentContext(identifier: "text", metadata: [metadata])
		connection.send(content: Data(text.utf8), contentContext: context, isComplete: true, completion: .idempotent)
	}

	private func ping(conn: Int) {
		guard let entry = connections[conn] else { return }
		let metadata = NWProtocolWebSocket.Metadata(opcode: .ping)
		metadata.setPongHandler(.main) { [weak self] error in
			guard let self, error == nil, self.connections[conn] != nil else { return }
			self.emit(entry.server, conn, "pong")
		}
		let context = NWConnection.ContentContext(identifier: "ping", metadata: [metadata])
		entry.connection.send(content: Data(), contentContext: context, isComplete: true, completion: .idempotent)
	}

	private func close(conn: Int, code: Int, reason: String) {
		guard let connection = connections[conn]?.connection else { return }
		// The closing handshake: our close frame, then the client's answer (see receive) ends the
		// connection. Cancelling right after sending could lose the frame when it follows a message.
		sendClose(connection, code: code, reason: reason, thenCancel: false)
		finish(conn, code: code, reason: reason, cancel: false)
		DispatchQueue.main.asyncAfter(deadline: .now() + 1) { connection.cancel() } // no answer
	}

	/// Sends a close frame; `thenCancel` drops the connection once it is out (when answering one).
	private func sendClose(_ connection: NWConnection, code: Int, reason: String, thenCancel: Bool) {
		let metadata = NWProtocolWebSocket.Metadata(opcode: .close)
		metadata.closeCode = Self.closeCode(code)
		let context = NWConnection.ContentContext(identifier: "close", metadata: [metadata])
		connection.send(
			content: Data(reason.utf8), contentContext: context, isComplete: true,
			completion: .contentProcessed { _ in if thenCancel { connection.cancel() } })
	}

	/// Reports `close` once, and forgets the connection.
	private func finish(_ conn: Int, code: Int, reason: String, cancel: Bool) {
		guard let entry = connections.removeValue(forKey: conn) else { return }
		if cancel { entry.connection.cancel() }
		emit(entry.server, conn, "close", reason, code)
	}

	// MARK: - Helpers

	static func closeCode(_ code: Int) -> NWProtocolWebSocket.CloseCode {
		switch code {
		case 3000...3999: return .applicationCode(UInt16(code))
		case 4000...4999: return .privateCode(UInt16(code))
		default: return .protocolCode(NWProtocolWebSocket.CloseCode.Defined(rawValue: UInt16(clamping: code)) ?? .normalClosure)
		}
	}

	static func number(_ code: NWProtocolWebSocket.CloseCode) -> Int {
		switch code {
		case .protocolCode(let defined): return Int(defined.rawValue)
		case .applicationCode(let value), .privateCode(let value): return Int(value)
		@unknown default: return 1005
		}
	}

	private static func describe(_ endpoint: NWEndpoint) -> String {
		if case .hostPort(let host, _) = endpoint {
			let text = "\(host)"
			return text.split(separator: "%").first.map(String.init) ?? text // drop an IPv6 zone
		}
		return "\(endpoint)"
	}

	/// This device's IPv4 addresses on its networks (Wi-Fi, Ethernet, hotspot bridge), what other
	/// devices on the same network connect to. Loopback and link-local (169.254.x) are left out.
	static func localAddresses() -> [String] {
		var result: [String] = []
		var list: UnsafeMutablePointer<ifaddrs>?
		guard getifaddrs(&list) == 0, let first = list else { return result }
		defer { freeifaddrs(list) }
		for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
			let entry = pointer.pointee
			guard let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
				entry.ifa_flags & UInt32(IFF_UP) != 0, entry.ifa_flags & UInt32(IFF_LOOPBACK) == 0
			else { continue }
			var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
			guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0
			else { continue }
			let ip = String(cString: host)
			if !ip.hasPrefix("169.254."), !result.contains(ip) { result.append(ip) }
		}
		return result
	}
}
