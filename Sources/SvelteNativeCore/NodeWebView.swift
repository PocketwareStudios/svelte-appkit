import Foundation
import WebKit

/// The `webview` element on macOS and iOS: a WKWebView. Attributes: `src` (a URL), `html` (a page,
/// with `baseUrl` for its relative links), `command` (from `postToWebView` / `evaluateInWebView`).
/// Events: `load`, `error` (`message`) and `message` (`data`: a string the page sent with
/// `window.appkit.postMessage(string)`).
public final class NodeWebView: WKWebView, WKScriptMessageHandler, WKNavigationDelegate {
	private var nodeId = 0
	private var onEvent: ((Int, String, [String: Any]) -> Void)?
	private var html: String?
	private var baseURL: URL?
	private var lastCommand = 0

	public init(id: Int, onEvent: @escaping (Int, String, [String: Any]) -> Void) {
		let content = WKUserContentController()
		let configuration = WKWebViewConfiguration()
		configuration.userContentController = content
		super.init(frame: .zero, configuration: configuration)
		nodeId = id
		self.onEvent = onEvent
		// The page talks to the app with `appkit.postMessage(string)`, the same as on Android.
		content.addUserScript(WKUserScript(
			source: "window.appkit = { postMessage: function (m) { window.webkit.messageHandlers.appkit.postMessage(String(m)); } };",
			injectionTime: .atDocumentStart, forMainFrameOnly: false))
		content.add(WeakScriptHandler(self), name: "appkit")
		navigationDelegate = self
		translatesAutoresizingMaskIntoConstraints = false
	}

	required init?(coder: NSCoder) { fatalError("not used") }

	public func setAttribute(_ name: String, _ value: AttributeValue) {
		switch name {
		case "src":
			guard let text = value.string, let url = URL(string: text) else { return }
			if url.isFileURL { loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent()) }
			else { load(URLRequest(url: url)) }
		case "html":
			html = value.string
			if let html { loadHTMLString(html, baseURL: baseURL) }
		case "baseUrl":
			baseURL = value.string.flatMap(URL.init(string:))
		case "command":
			run(value.string)
		default: break
		}
	}

	/// `{ seq, type: 'post' | 'eval', data | js }`: each command has its own `seq`, so sending the
	/// same payload twice still arrives twice.
	private func run(_ json: String?) {
		guard let json, let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
			  let seq = (object["seq"] as? NSNumber)?.intValue, seq != lastCommand else { return }
		lastCommand = seq
		switch object["type"] as? String {
		case "post":
			let data = object["data"] as? String ?? ""
			evaluateJavaScript("window.dispatchEvent(new MessageEvent('message', { data: \(Self.literal(data)) }))")
		case "eval":
			if let js = object["js"] as? String { evaluateJavaScript(js) }
		default: break
		}
	}

	/// A JavaScript string literal.
	static func literal(_ text: String) -> String {
		let data = try? JSONSerialization.data(withJSONObject: [text], options: [])
		let array = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
		return String(array.dropFirst().dropLast())
	}

	public func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
		onEvent?(nodeId, "message", ["data": "\(message.body)"])
	}

	public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
		onEvent?(nodeId, "load", [:])
	}

	public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
		onEvent?(nodeId, "error", ["message": error.localizedDescription])
	}

	public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
		onEvent?(nodeId, "error", ["message": error.localizedDescription])
	}
}

/// WKUserContentController retains its handlers: this keeps the web view from being retained by it.
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
	private weak var target: WKScriptMessageHandler?
	init(_ target: WKScriptMessageHandler) { self.target = target }
	func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
		target?.userContentController(controller, didReceive: message)
	}
}
