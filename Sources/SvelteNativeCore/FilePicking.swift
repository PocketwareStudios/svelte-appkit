import Foundation
import UniformTypeIdentifiers

/// What the `files` module's macOS and iOS implementations share: MIME types to content types, and
/// reading the picked file into the answer JS gets.
public enum FilePicking {
	/// `image/*`, `audio/mpeg`, … as content types; everything when none is given.
	public static func contentTypes(_ mimeTypes: [String]) -> [UTType] {
		let types = mimeTypes.compactMap { mime -> UTType? in
			switch mime {
			case "*/*": return .item
			case "image/*": return .image
			case "audio/*": return .audio
			case "video/*": return .movie
			case "text/*": return .text
			default: return UTType(mimeType: mime)
			}
		}
		return types.isEmpty ? [.item] : types
	}

	/// Reads `url` off the main thread and answers with `{ name, type, size, data }` (`data` is
	/// base64), or rejects with `too-large` / `read`. The file is a copy or security-scoped: it is
	/// read once and not kept.
	public static func answer(_ reply: ModuleReply, url: URL, maxBytes: Int) {
		DispatchQueue.global(qos: .userInitiated).async {
			let scoped = url.startAccessingSecurityScopedResource()
			defer { if scoped { url.stopAccessingSecurityScopedResource() } }
			let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
			guard size <= maxBytes else {
				return DispatchQueue.main.async { reply.reject("too-large", "\(url.lastPathComponent) is \(size) bytes, over the limit of \(maxBytes)") }
			}
			guard let data = try? Data(contentsOf: url) else {
				return DispatchQueue.main.async { reply.reject("read", "couldn't read \(url.lastPathComponent)") }
			}
			let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
			let result: [String: Any] = ["name": url.lastPathComponent, "type": type, "size": data.count, "data": data.base64EncodedString()]
			DispatchQueue.main.async { reply.resolve(result) }
		}
	}

	/// `{ types?: string[], maxBytes?: number }`, the first argument of `pick`.
	public static func options(_ args: [Any]) -> (types: [String], maxBytes: Int) {
		let options = args.first as? [String: Any]
		return (options?["types"] as? [String] ?? [], (options?["maxBytes"] as? NSNumber)?.intValue ?? 50 * 1024 * 1024)
	}
}
