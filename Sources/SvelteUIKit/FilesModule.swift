#if os(iOS)
import PhotosUI
import SvelteNativeCore
import UIKit

/// The built-in `files` native module (svelte-appkit/files): `pick({ types, maxBytes, maxPixels,
/// photos })` opens the system's document picker, or with `photos` the photo library (it runs outside
/// the app and needs no permission), and answers with the chosen file's `{ name, type, size, data }` (base64),
/// or null when the user cancels.
final class FilesModule: NSObject, NativeModule, UIDocumentPickerDelegate, PHPickerViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
	let name = "files"
	private weak var host: ModuleHost?
	private var pending: (reply: ModuleReply, options: FilePicking.Options)?

	func attach(to host: ModuleHost) { self.host = host }

	func call(_ method: String, args: [Any], reply: ModuleReply) {
		guard method == "pick" else { return reply.reject("unknown-method", "the files module has no method \"\(method)\"") }
		guard pending == nil else { return reply.reject("busy", "a file is already being picked") }
		guard var top = (host?.window as? UIWindow)?.rootViewController else { return reply.reject("unavailable", "no window to present the picker from") }
		while let presented = top.presentedViewController { top = presented }
		let options = FilePicking.options(args)
		pending = (reply, options)
		if options.photos {
			var configuration = PHPickerConfiguration()
			configuration.filter = .images
			let picker = PHPickerViewController(configuration: configuration)
			picker.delegate = self
			picker.presentationController?.delegate = self // swiped away: PHPicker doesn't always say so
			return top.present(picker, animated: true)
		}
		let picker = UIDocumentPickerViewController(forOpeningContentTypes: FilePicking.contentTypes(options.types), asCopy: true)
		picker.delegate = self
		picker.allowsMultipleSelection = false
		top.present(picker, animated: true)
	}

	func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
		guard let pending, let url = urls.first else { return documentPickerWasCancelled(controller) }
		self.pending = nil
		FilePicking.answer(pending.reply, url: url, options: pending.options)
	}

	func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
		picker.dismiss(animated: true)
		guard let pending else { return }
		self.pending = nil
		guard let provider = results.first?.itemProvider else { return pending.reply.resolve(nil) }
		_ = provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { url, error in
			// The file is deleted when this returns: keep a copy to read
			let copy = url.map { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent($0.lastPathComponent) }
			do {
				guard let url, let copy else { throw error ?? CocoaError(.fileReadUnknown) }
				try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
				try FileManager.default.copyItem(at: url, to: copy)
				DispatchQueue.main.async {
					FilePicking.answer(pending.reply, url: copy, options: pending.options, deleteAfter: true)
				}
			} catch {
				DispatchQueue.main.async { pending.reply.reject("read", "couldn't read the photo: \(error.localizedDescription)") }
			}
		}
	}

	func presentationControllerDidDismiss(_ controller: UIPresentationController) {
		pending?.reply.resolve(nil)
		pending = nil
	}

	func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
		pending?.reply.resolve(nil)
		pending = nil
	}
}
#endif
