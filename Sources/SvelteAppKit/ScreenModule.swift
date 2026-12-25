#if os(macOS)
import AppKit
import IOKit.pwr_mgt
import SvelteNativeCore

/// The built-in `screen` native module (svelte-appkit/device): `keepAwake(on)` stops the display from
/// sleeping while it is on (a power assertion), e.g. while hosting a session.
final class ScreenModule: NativeModule {
	let name = "screen"
	private var assertion: IOPMAssertionID = 0

	func call(_ method: String, args: [Any], reply: ModuleReply) {
		switch method {
		case "keepAwake":
			setKeepAwake((args.first as? Bool) ?? true)
			reply.resolve()
		case "openUrl":
			guard let text = args.first as? String, let url = URL(string: text), ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") else {
				return reply.reject("bad-url", "openUrl takes an http(s) or mailto: URL")
			}
			reply.resolve(NSWorkspace.shared.open(url))
		default:
			reply.reject("unknown-method", "the screen module has no method \"\(method)\"")
		}
	}

	private func setKeepAwake(_ on: Bool) {
		if on, assertion == 0 {
			IOPMAssertionCreateWithName(
				kIOPMAssertPreventUserIdleDisplaySleep as CFString,
				IOPMAssertionLevel(kIOPMAssertionLevelOn),
				"svelte-appkit: keep the screen awake" as CFString,
				&assertion
			)
		} else if !on, assertion != 0 {
			IOPMAssertionRelease(assertion)
			assertion = 0
		}
	}

	deinit { if assertion != 0 { IOPMAssertionRelease(assertion) } }
}
#endif
