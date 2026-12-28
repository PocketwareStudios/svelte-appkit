import Foundation
import ImageIO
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
	/// base64), or rejects with `too-large` / `read`. With `maxPixels`, a picture is answered as a JPEG
	/// whose longest side is at most that. The file is a copy or security-scoped: it is
	/// read once and not kept.
	public static func answer(_ reply: ModuleReply, url: URL, options: Options, deleteAfter: Bool = false) {
		let maxBytes = options.maxBytes
		DispatchQueue.global(qos: .userInitiated).async {
			// (a copy made for this, in a folder of its own)
			defer { if deleteAfter { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) } }
			let scoped = url.startAccessingSecurityScopedResource()
			defer { if scoped { url.stopAccessingSecurityScopedResource() } }
			let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
			guard size <= maxBytes else {
				return DispatchQueue.main.async { reply.reject("too-large", "\(url.lastPathComponent) is \(size) bytes, over the limit of \(maxBytes)") }
			}
			if let maxPixels = options.maxPixels {
				guard let jpeg = smallJPEG(url, maxPixels: maxPixels) else {
					return DispatchQueue.main.async { reply.reject("read", "\(url.lastPathComponent) is not a picture this device can read") }
				}
				let name = url.deletingPathExtension().lastPathComponent + ".jpg"
				let result: [String: Any] = ["name": name, "type": "image/jpeg", "size": jpeg.count, "data": jpeg.base64EncodedString()]
				return DispatchQueue.main.async { reply.resolve(result) }
			}
			guard let data = try? Data(contentsOf: url) else {
				return DispatchQueue.main.async { reply.reject("read", "couldn't read \(url.lastPathComponent)") }
			}
			let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
			let result: [String: Any] = ["name": url.lastPathComponent, "type": type, "size": data.count, "data": data.base64EncodedString()]
			DispatchQueue.main.async { reply.resolve(result) }
		}
	}

	/// The picture upright (its EXIF rotation applied), without its metadata (where it was taken…), on
	/// white where it was transparent. Never enlarged.
	static func smallJPEG(_ url: URL, maxPixels: Int) -> Data? {
		let thumbnail: [CFString: Any] = [
			kCGImageSourceCreateThumbnailFromImageAlways: true,
			kCGImageSourceCreateThumbnailWithTransform: true,
			kCGImageSourceThumbnailMaxPixelSize: maxPixels,
		]
		guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
			let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnail as CFDictionary),
			let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
				space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
		else { return nil }
		let whole = CGRect(x: 0, y: 0, width: image.width, height: image.height)
		context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
		context.fill(whole)
		context.draw(image, in: whole)
		let data = NSMutableData()
		guard let flat = context.makeImage(),
			let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
		else { return nil }
		CGImageDestinationAddImage(destination, flat, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
		return CGImageDestinationFinalize(destination) ? data as Data : nil
	}

	/// The first argument of `pick` (PickFileOptions in files.ts).
	public struct Options {
		public let types: [String]
		public let maxBytes: Int
		public let maxPixels: Int?
		public let photos: Bool
	}

	public static func options(_ args: [Any]) -> Options {
		let options = args.first as? [String: Any]
		return Options(
			types: options?["types"] as? [String] ?? [],
			maxBytes: (options?["maxBytes"] as? NSNumber)?.intValue ?? 50 * 1024 * 1024,
			maxPixels: (options?["maxPixels"] as? NSNumber).map { max(1, $0.intValue) },
			photos: (options?["photos"] as? NSNumber)?.boolValue ?? false)
	}
}
