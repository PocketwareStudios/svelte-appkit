import CryptoKit
import Foundation
import JavaScriptCore
import Network

/// The WebSocket client behind web.ts's `WebSocket` on macOS and iOS (`wsOpen`, `wsSend`, `wsClose`,
/// installed by WebHost): RFC 6455 written out over a plain TCP (ws://) or TLS (wss://) NWConnection.
///
/// Why not a system client:
/// - URLSessionWebSocketTask: on macOS 26 its `cancel(with:reason:)` drops the connection without
///   sending the close frame, so servers saw every client close as 1006.
/// - NWProtocolWebSocket: its handshake sends `Upgrade: WebSocket`, which Elysia (Bun) refuses with a
///   404 (it only takes lowercase), and it can't be overridden.
///
/// Text messages (binary ones arrive as UTF-8 text, like the rest of web.ts), fragmented messages,
/// ping/pong and the closing handshake. Everything runs on the main queue.
///
///   __wsEvent(id, type, data, code)     type: open | message | error | close
final class SocketClient {
	private final class Socket {
		let connection: NWConnection
		let key = Data((0..<16).map { _ in UInt8.random(in: 0...255) }).base64EncodedString()
		var open = false
		var buffer = Data()
		/// A fragmented message being received: its opcode and the payload so far.
		var partial: (opcode: UInt8, payload: Data)?
		/// The code and reason JS asked for in close(), until the server answers.
		var closing: (code: Int, reason: String)?

		init(connection: NWConnection) {
			self.connection = connection
		}
	}

	private weak var context: JSContext?
	private var sockets: [Int: Socket] = [:]

	init(context: JSContext) {
		self.context = context
	}

	private func emit(_ id: Int, _ type: String, _ data: String = "", _ code: Int = 0) {
		context?.objectForKeyedSubscript("__wsEvent")?.call(withArguments: [id, type, data, code])
	}

	// MARK: - From JS

	func open(id: Int, url: String, protocols: String) {
		guard let target = URL(string: url), let scheme = target.scheme?.lowercased(), ["ws", "wss"].contains(scheme),
			let host = target.host, !host.isEmpty
		else {
			return DispatchQueue.main.async {
				self.emit(id, "error", "invalid WebSocket URL: \(url)")
				self.emit(id, "close", "", 1006)
			}
		}
		let secure = scheme == "wss"
		let port = target.port ?? (secure ? 443 : 80)
		let connection = NWConnection(
			host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: UInt16(clamping: port)) ?? 80,
			using: secure ? .tls : .tcp)
		let socket = Socket(connection: connection)
		sockets[id] = socket

		var path = target.path.isEmpty ? "/" : target.path
		if let query = target.query { path += "?\(query)" }
		let hostHeader = target.port.map { "\(host.contains(":") ? "[\(host)]" : host):\($0)" } ?? host
		let list = (try? JSONSerialization.jsonObject(with: Data(protocols.utf8)) as? [String]) ?? []
		var request = "GET \(path) HTTP/1.1\r\nHost: \(hostHeader)\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
		request += "Sec-WebSocket-Key: \(socket.key)\r\nSec-WebSocket-Version: 13\r\n"
		if !list.isEmpty { request += "Sec-WebSocket-Protocol: \(list.joined(separator: ", "))\r\n" }
		request += "\r\n"

		connection.stateUpdateHandler = { [weak self] state in
			guard let self, self.sockets[id] === socket else { return }
			switch state {
			case .ready:
				connection.send(content: Data(request.utf8), completion: .contentProcessed { _ in })
				self.read(id, socket)
			case .waiting(let error) where !socket.open:
				self.fail(id, "\(error)") // refused or unreachable: fail, as a browser does, rather than wait
			case .failed(let error):
				// A close frame may still be in a pending read's data: let read handle it first.
				DispatchQueue.main.async { self.fail(id, "\(error)") }
			default:
				break
			}
		}
		connection.start(queue: .main)
	}

	func send(id: Int, text: String) {
		guard let socket = sockets[id], socket.open, socket.closing == nil else { return }
		write(socket, opcode: 0x1, payload: Data(text.utf8))
	}

	func close(id: Int, code: Int, reason: String) {
		guard let socket = sockets[id], socket.closing == nil else { return }
		socket.closing = (code, reason)
		guard socket.open else { return finish(id, code: code, reason: reason) } // still connecting
		write(socket, opcode: 0x8, payload: Self.closePayload(code, reason))
		// The server answers with its own close frame (see handle); don't wait for it forever.
		DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
			guard let self, self.sockets[id] === socket else { return }
			self.finish(id, code: code, reason: reason)
		}
	}

	// MARK: - Reading

	private func read(_ id: Int, _ socket: Socket) {
		socket.connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
			guard let self, self.sockets[id] === socket else { return }
			if let data { socket.buffer.append(data) }
			if !socket.open, !self.handshake(id, socket) {
				if self.sockets[id] === socket, !isComplete, error == nil { self.read(id, socket) } // more to come
				else if self.sockets[id] === socket { self.fail(id, "connection closed during the handshake") }
				return
			}
			while socket.open, self.sockets[id] === socket, let frame = Self.nextFrame(&socket.buffer) {
				self.handle(id, socket, frame)
			}
			guard self.sockets[id] === socket else { return } // closed while handling
			if isComplete || error != nil {
				if let asked = socket.closing { return self.finish(id, code: asked.code, reason: asked.reason) }
				return self.fail(id, error.map { "\($0)" } ?? "connection closed without a close frame")
			}
			self.read(id, socket)
		}
	}

	/// Checks the server's 101 answer once it is all in. Returns false if it isn't yet, or failed.
	private func handshake(_ id: Int, _ socket: Socket) -> Bool {
		guard let end = socket.buffer.range(of: Data("\r\n\r\n".utf8)) else {
			if socket.buffer.count > 16 * 1024 { fail(id, "handshake answer too long") }
			return false
		}
		let head = String(decoding: socket.buffer[..<end.lowerBound], as: UTF8.self)
		socket.buffer = Data(socket.buffer[end.upperBound...])
		let lines = head.components(separatedBy: "\r\n")
		let status = lines.first ?? ""
		guard status.split(separator: " ").dropFirst().first == "101" else {
			fail(id, "WebSocket handshake refused: \(status)")
			return false
		}
		let accept = lines.dropFirst().first { $0.lowercased().hasPrefix("sec-websocket-accept:") }?
			.split(separator: ":", maxSplits: 1).last?.trimmingCharacters(in: .whitespaces)
		let expected = Data(Insecure.SHA1.hash(data: Data((socket.key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8)))
			.base64EncodedString()
		guard accept == expected else {
			fail(id, "WebSocket handshake: wrong Sec-WebSocket-Accept")
			return false
		}
		socket.open = true
		emit(id, "open")
		return sockets[id] === socket // JS may have closed it from onopen
	}

	private struct Frame {
		let fin: Bool
		let opcode: UInt8
		let payload: Data
	}

	/// Takes one whole frame off the front of `buffer` (server frames are unmasked), if it is all in.
	private static func nextFrame(_ buffer: inout Data) -> Frame? {
		let bytes = [UInt8](buffer.prefix(14))
		guard bytes.count >= 2 else { return nil }
		var length = Int(bytes[1] & 0x7f)
		var offset = 2
		if length == 126 {
			guard bytes.count >= 4 else { return nil }
			length = Int(bytes[2]) << 8 | Int(bytes[3])
			offset = 4
		} else if length == 127 {
			guard bytes.count >= 10 else { return nil }
			length = bytes[2..<10].reduce(0) { $0 << 8 | Int($1) }
			offset = 10
		}
		let masked = bytes[1] & 0x80 != 0
		let maskOffset = offset
		if masked { offset += 4 }
		guard buffer.count >= offset + length else { return nil }
		let start = buffer.startIndex
		var payload = Data(buffer[(start + offset)..<(start + offset + length)])
		if masked {
			let mask = [UInt8](buffer[(start + maskOffset)..<(start + maskOffset + 4)])
			for i in 0..<payload.count { payload[payload.startIndex + i] ^= mask[i % 4] }
		}
		buffer = Data(buffer[(start + offset + length)...])
		return Frame(fin: bytes[0] & 0x80 != 0, opcode: bytes[0] & 0x0f, payload: payload)
	}

	private func handle(_ id: Int, _ socket: Socket, _ frame: Frame) {
		switch frame.opcode {
		case 0x0, 0x1, 0x2: // continuation, text, binary
			if frame.opcode != 0x0 { socket.partial = (frame.opcode, Data()) }
			guard var partial = socket.partial else { return }
			partial.payload.append(frame.payload)
			socket.partial = frame.fin ? nil : partial
			if frame.fin { emit(id, "message", String(decoding: partial.payload, as: UTF8.self)) }
		case 0x8: // close
			let bytes = [UInt8](frame.payload)
			let code = bytes.count >= 2 ? Int(bytes[0]) << 8 | Int(bytes[1]) : 1005
			let reason = bytes.count > 2 ? String(decoding: bytes[2...], as: UTF8.self) : ""
			if socket.closing == nil {
				// The server closed first: answer with the same code, then go.
				write(socket, opcode: 0x8, payload: Self.closePayload(code == 1005 ? 1000 : code, ""))
			}
			finish(id, code: code, reason: reason)
		case 0x9: // ping
			write(socket, opcode: 0xA, payload: frame.payload)
		default: // pong, reserved
			break
		}
	}

	// MARK: - Writing

	/// Sends one final frame, masked as every client frame must be.
	private func write(_ socket: Socket, opcode: UInt8, payload: Data) {
		var frame = Data([0x80 | opcode])
		let count = payload.count
		if count < 126 {
			frame.append(0x80 | UInt8(count))
		} else if count <= 0xffff {
			frame.append(contentsOf: [0x80 | 126, UInt8(count >> 8), UInt8(count & 0xff)])
		} else {
			frame.append(0x80 | 127)
			frame.append(contentsOf: (0..<8).reversed().map { UInt8((count >> ($0 * 8)) & 0xff) })
		}
		let mask = (0..<4).map { _ in UInt8.random(in: 0...255) }
		frame.append(contentsOf: mask)
		frame.append(contentsOf: payload.enumerated().map { $0.element ^ mask[$0.offset % 4] })
		socket.connection.send(content: frame, completion: .contentProcessed { _ in })
	}

	private static func closePayload(_ code: Int, _ reason: String) -> Data {
		var payload = Data([UInt8((code >> 8) & 0xff), UInt8(code & 0xff)])
		payload.append(Data(reason.utf8.prefix(123)))
		return payload
	}

	// MARK: - Ending

	private func fail(_ id: Int, _ message: String) {
		guard sockets[id] != nil else { return }
		emit(id, "error", message)
		finish(id, code: 1006, reason: "")
	}

	/// Reports `close` once, and forgets the socket. The connection ends once what was written is out.
	private func finish(_ id: Int, code: Int, reason: String) {
		guard let socket = sockets.removeValue(forKey: id) else { return }
		let connection = socket.connection
		connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
			connection.cancel()
		})
		emit(id, "close", reason, code)
	}
}
