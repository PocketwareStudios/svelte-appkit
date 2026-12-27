#if os(iOS)
import SvelteNativeCore
import UIKit

/// The built-in `screen` native module (svelte-appkit/device): `keepAwake(on)` stops the screen from
/// dimming and locking while the app is in front (`isIdleTimerDisabled`), e.g. while hosting a session.
final class ScreenModule: NativeModule {
	let name = "screen"
	private weak var host: ModuleHost?
	private var size: [String: Any]?

	func attach(to host: ModuleHost) { self.host = host }

	/// The app's view got this size: tells JS.
	func sized(_ size: CGSize) {
		let value: [String: Any] = ["width": Double(size.width), "height": Double(size.height)]
		self.size = value
		host?.emit("size", value)
	}

	private var controller: SvelteViewController? { (host?.window as? UIWindow)?.rootViewController as? SvelteViewController }

	func call(_ method: String, args: [Any], reply: ModuleReply) {
		switch method {
		case "keepAwake":
			UIApplication.shared.isIdleTimerDisabled = (args.first as? Bool) ?? true
			reply.resolve()
		case "size":
			reply.resolve(size)
		case "setOrientation":
			guard let controller else { return reply.resolve(false) }
			controller.setOrientation(args.first as? String ?? "default")
			reply.resolve(true)
		case "setFullscreen":
			guard let controller else { return reply.resolve(false) }
			controller.setFullscreen((args.first as? Bool) ?? true)
			reply.resolve(true)
		case "setAppearance":
			let mode = args.first as? String ?? "system"
			DispatchQueue.main.async {
				let style: UIUserInterfaceStyle = mode == "dark" ? .dark : mode == "light" ? .light : .unspecified
				for scene in UIApplication.shared.connectedScenes {
					for window in (scene as? UIWindowScene)?.windows ?? [] { window.overrideUserInterfaceStyle = style }
				}
				reply.resolve(true)
			}
		case "openUrl":
			guard let text = args.first as? String, let url = URL(string: text), ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") else {
				return reply.reject("bad-url", "openUrl takes an http(s) or mailto: URL")
			}
			UIApplication.shared.open(url) { reply.resolve($0) }
		case "copyText":
			guard let text = args.first as? String else { return reply.reject("bad-text", "copyText takes a string") }
			UIPasteboard.general.string = text
			reply.resolve()
		case "readText":
			reply.resolve(UIPasteboard.general.string)
		case "shareText":
			guard let text = args.first as? String, !text.isEmpty else { return reply.reject("bad-text", "shareText takes a non-empty string") }
			DispatchQueue.main.async { self.share(text, reply: reply) }
		default:
			reply.reject("unknown-method", "the screen module has no method \"\(method)\"")
		}
	}

	/// The system share sheet. Resolves true when the user picked a target, false when they dismissed it.
	private func share(_ text: String, reply: ModuleReply) {
		let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
			?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
		guard var top = scene?.windows.first(where: \.isKeyWindow)?.rootViewController ?? scene?.windows.first?.rootViewController else {
			return reply.reject("unavailable", "no window to present the share sheet in")
		}
		while let presented = top.presentedViewController { top = presented }
		let sheet = UIActivityViewController(activityItems: [text], applicationActivities: nil)
		// iPad shows it as a popover and insists on an anchor
		sheet.popoverPresentationController?.sourceView = top.view
		sheet.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
		sheet.popoverPresentationController?.permittedArrowDirections = []
		sheet.completionWithItemsHandler = { _, completed, _, _ in reply.resolve(completed) }
		top.present(sheet, animated: true)
	}
}
#endif
