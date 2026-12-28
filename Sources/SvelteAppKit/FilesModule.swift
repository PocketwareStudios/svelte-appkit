#if os(macOS)
import AppKit
import SvelteNativeCore

/// The built-in `files` native module (svelte-appkit/files): `pick({ types, maxBytes, maxPixels })` opens an
/// open panel and answers with the chosen file's `{ name, type, size, data }` (base64), or null when
/// the user cancels.
final class FilesModule: NativeModule {
	let name = "files"
	private var busy = false

	func call(_ method: String, args: [Any], reply: ModuleReply) {
		guard method == "pick" else { return reply.reject("unknown-method", "the files module has no method \"\(method)\"") }
		guard !busy else { return reply.reject("busy", "a file is already being picked") }
		busy = true
		let options = FilePicking.options(args)
		let panel = NSOpenPanel()
		panel.canChooseFiles = true
		panel.canChooseDirectories = false
		panel.allowsMultipleSelection = false
		panel.allowedContentTypes = FilePicking.contentTypes(options.types)
		panel.begin { [weak self] response in
			self?.busy = false
			if response == .OK, let url = panel.url { FilePicking.answer(reply, url: url, options: options) }
			else { reply.resolve(nil) }
		}
	}
}
#endif
