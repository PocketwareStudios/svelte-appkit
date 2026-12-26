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
		case "setAppearance":
			let mode = args.first as? String ?? "system"
			DispatchQueue.main.async {
				NSApp.appearance = mode == "dark" ? NSAppearance(named: .darkAqua) : mode == "light" ? NSAppearance(named: .aqua) : nil
				reply.resolve(true)
			}
		case "isDark":
			DispatchQueue.main.async {
				reply.resolve(NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
			}
		case "openUrl":
			guard let text = args.first as? String, let url = URL(string: text), ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") else {
				return reply.reject("bad-url", "openUrl takes an http(s) or mailto: URL")
			}
			reply.resolve(NSWorkspace.shared.open(url))
		case "copyText":
			guard let text = args.first as? String else { return reply.reject("bad-text", "copyText takes a string") }
			NSPasteboard.general.clearContents()
			NSPasteboard.general.setString(text, forType: .string)
			reply.resolve()
		case "readText":
			reply.resolve(NSPasteboard.general.string(forType: .string))
		case "shareText":
			guard let text = args.first as? String, !text.isEmpty else { return reply.reject("bad-text", "shareText takes a non-empty string") }
			DispatchQueue.main.async {
				guard let view = NSApp.keyWindow?.contentView ?? NSApp.windows.first?.contentView else {
					return reply.reject("unavailable", "no window to show the share menu in")
				}
				// The picker has no completion callback here: it resolves once shown.
				NSSharingServicePicker(items: [text]).show(relativeTo: NSRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1), of: view, preferredEdge: .minY)
				reply.resolve(true)
			}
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
