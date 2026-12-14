import Foundation

/// Fetches the bytes of an `<img src>`: `data:` URLs (base64 or percent-encoded), `http(s)://`
/// (URLSession) and `file://`. Results are cached by `src`, and the completion always runs later
/// on the main thread, even for cached and data: sources (like the DOM, `load` never fires during
/// the render that set `src`). Decoding the bytes is left to each platform (NSImage / UIImage).
public final class ImageLoader {
	public static let shared = ImageLoader()

	private let cache = NSCache<NSString, NSData>()

	public init() {
		cache.totalCostLimit = 64 * 1024 * 1024
	}

	public func load(_ src: String, completion: @escaping (Data?) -> Void) {
		let deliver = { (data: Data?) in DispatchQueue.main.async { completion(data) } }
		if let cached = cache.object(forKey: src as NSString) {
			return deliver(cached as Data)
		}
		let store = { [cache] (data: Data?) in
			if let data { cache.setObject(data as NSData, forKey: src as NSString, cost: data.count) }
			deliver(data)
		}

		if src.hasPrefix("data:") {
			return store(Self.decodeDataURL(src))
		}
		guard let url = URL(string: src), let scheme = url.scheme?.lowercased() else { return deliver(nil) }
		switch scheme {
		case "http", "https":
			URLSession.shared.dataTask(with: url) { data, response, error in
				let status = (response as? HTTPURLResponse)?.statusCode ?? 0
				store(error == nil && (200..<300).contains(status) ? data : nil)
			}.resume()
		case "file":
			DispatchQueue.global(qos: .userInitiated).async { store(try? Data(contentsOf: url)) }
		default:
			deliver(nil)
		}
	}

	/// `data:[<mime>][;base64],<payload>`
	static func decodeDataURL(_ src: String) -> Data? {
		guard let comma = src.firstIndex(of: ",") else { return nil }
		let header = src[src.index(src.startIndex, offsetBy: 5)..<comma]
		let payload = String(src[src.index(after: comma)...])
		if header.hasSuffix(";base64") {
			return Data(base64Encoded: payload, options: .ignoreUnknownCharacters)
		}
		return payload.removingPercentEncoding?.data(using: .utf8)
	}
}
