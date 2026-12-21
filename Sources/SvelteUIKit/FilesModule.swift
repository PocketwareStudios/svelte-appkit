#if os(iOS)
import SvelteNativeCore
import UIKit

/// The built-in `files` native module (svelte-appkit/files): `pick({ types, maxBytes })` opens the
/// system's document picker and answers with the chosen file's `{ name, type, size, data }` (base64),
/// or null when the user cancels.
final class FilesModule: NSObject, NativeModule, UIDocumentPickerDelegate {
	let name = "files"
	private weak var host: ModuleHost?
	private var pending: (reply: ModuleReply, maxBytes: Int)?

	func attach(to host: ModuleHost) { self.host = host }

	func call(_ method: String, args: [Any], reply: ModuleReply) {
		guard method == "pick" else { return reply.reject("unknown-method", "the files module has no method \"\(method)\"") }
		guard pending == nil else { return reply.reject("busy", "a file is already being picked") }
		guard var top = (host?.window as? UIWindow)?.rootViewController else { return reply.reject("unavailable", "no window to present the picker from") }
		while let presented = top.presentedViewController { top = presented }
		let options = FilePicking.options(args)
		let picker = UIDocumentPickerViewController(forOpeningContentTypes: FilePicking.contentTypes(options.types), asCopy: true)
		picker.delegate = self
		picker.allowsMultipleSelection = false
		pending = (reply, options.maxBytes)
		top.present(picker, animated: true)
	}

	func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
		guard let pending, let url = urls.first else { return documentPickerWasCancelled(controller) }
		self.pending = nil
		FilePicking.answer(pending.reply, url: url, maxBytes: pending.maxBytes)
	}

	func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
		pending?.reply.resolve(nil)
		pending = nil
	}
}
#endif
