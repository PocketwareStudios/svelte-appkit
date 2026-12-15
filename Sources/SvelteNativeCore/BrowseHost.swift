import Foundation
import JavaScriptCore
import Network

/// The host side of packages/svelte-appkit/src/discovery.ts on macOS and iOS: finds Bonjour services
/// with NWBrowser, and resolves each to an IPv4 address and port (by opening a TCP connection to it
/// and reading where it went). Everything runs on the main queue.
///
///   __browseEvent(browserId, type, name, host, port)
///     found  a service, resolved: name, host ("192.168.2.1"), port
///     lost   a service went away: name
///     error  name = message (the browse failed: on iOS, usually a missing NSBonjourServices entry)
final class BrowseHost {
	private weak var context: JSContext?
	private var browsers: [Int: NWBrowser] = [:]
	private var resolving: [NWConnection] = []

	init(context: JSContext) {
		self.context = context
	}

	func install(on native: JSValue) {
		let start: @convention(block) (Int, String) -> Void = { [weak self] in self?.start(id: $0, type: $1) }
		let stop: @convention(block) (Int) -> Void = { [weak self] in self?.stop(id: $0) }
		native.setObject(start, forKeyedSubscript: "browseStart" as NSString)
		native.setObject(stop, forKeyedSubscript: "browseStop" as NSString)
	}

	private func emit(_ id: Int, _ type: String, _ name: String, _ host: String = "", _ port: Int = 0) {
		context?.objectForKeyedSubscript("__browseEvent")?.call(withArguments: [id, type, name, host, port])
	}

	private func start(id: Int, type: String) {
		let browser = NWBrowser(for: .bonjour(type: type, domain: nil), using: .tcp)
		browser.stateUpdateHandler = { [weak self, weak browser] state in
			guard let self, let browser, self.browsers[id] === browser else { return }
			if case .failed(let error) = state {
				self.emit(id, "error", "\(error)")
				self.stop(id: id)
			} else if case .waiting(let error) = state {
				self.emit(id, "error", "\(error)") // e.g. Local Network permission refused
			}
		}
		browser.browseResultsChangedHandler = { [weak self, weak browser] _, changes in
			guard let self, let browser, self.browsers[id] === browser else { return }
			for change in changes {
				switch change {
				case .added(let result):
					self.resolve(result.endpoint, browser: id)
				case .removed(let result):
					if case .service(let name, _, _, _) = result.endpoint { self.emit(id, "lost", name) }
				default:
					break
				}
			}
		}
		browsers[id] = browser
		browser.start(queue: .main)
	}

	private func stop(id: Int) {
		browsers.removeValue(forKey: id)?.cancel()
	}

	/// Opens (then drops) a TCP connection to the service, IPv4 only, to learn its address and port.
	private func resolve(_ endpoint: NWEndpoint, browser: Int) {
		guard case .service(let name, _, _, _) = endpoint else { return }
		let parameters = NWParameters.tcp
		(parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
		let connection = NWConnection(to: endpoint, using: parameters)
		resolving.append(connection)
		let done = { [weak self] in
			connection.cancel()
			self?.resolving.removeAll { $0 === connection }
		}
		connection.stateUpdateHandler = { [weak self] state in
			guard let self else { return }
			switch state {
			case .ready:
				if self.browsers[browser] != nil,
					case .hostPort(let host, let port)? = connection.currentPath?.remoteEndpoint
				{
					let text = "\(host)".split(separator: "%").first.map(String.init) ?? "\(host)"
					self.emit(browser, "found", name, text, Int(port.rawValue))
				}
				done()
			case .failed, .waiting:
				done()
			default:
				break
			}
		}
		connection.start(queue: .main)
	}
}
