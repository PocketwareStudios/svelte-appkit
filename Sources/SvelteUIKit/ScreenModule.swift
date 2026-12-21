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
		default:
			reply.reject("unknown-method", "the screen module has no method \"\(method)\"")
		}
	}
}
#endif
