#if os(iOS)
import SvelteNativeCore
import UIKit

/// The built-in `screen` native module (svelte-appkit/device): `keepAwake(on)` stops the screen from
/// dimming and locking while the app is in front (`isIdleTimerDisabled`), e.g. while hosting a session.
final class ScreenModule: NativeModule {
	let name = "screen"

	func call(_ method: String, args: [Any], reply: ModuleReply) {
		switch method {
		case "keepAwake":
			UIApplication.shared.isIdleTimerDisabled = (args.first as? Bool) ?? true
			reply.resolve()
		case "openUrl":
			guard let text = args.first as? String, let url = URL(string: text), ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") else {
				return reply.reject("bad-url", "openUrl takes an http(s) or mailto: URL")
			}
			UIApplication.shared.open(url) { reply.resolve($0) }
		default:
			reply.reject("unknown-method", "the screen module has no method \"\(method)\"")
		}
	}
}
#endif
