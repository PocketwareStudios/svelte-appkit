#if os(iOS)
import UIKit

/// A view controller for a `SvelteHost` that lets the app turn the screen and hide the system's bars
/// (svelte-appkit/device `setOrientation`, `setFullscreen`). Make it the window's root:
///
///     window.rootViewController = SvelteViewController(host: host, orientations: .portrait)
///
/// `orientations` is what the app starts with; Info.plist's UISupportedInterfaceOrientations must list
/// every orientation the app ever asks for.
public final class SvelteViewController: UIViewController {
	private let host: SvelteHost
	private let own: UIInterfaceOrientationMask
	private var allowed: UIInterfaceOrientationMask
	private var fullscreen = false

	public init(host: SvelteHost, orientations: UIInterfaceOrientationMask = .allButUpsideDown) {
		self.host = host
		own = orientations
		allowed = orientations
		super.init(nibName: nil, bundle: nil)
	}

	required init?(coder: NSCoder) { fatalError("not used") }

	public override func loadView() { view = host.view }

	public override var supportedInterfaceOrientations: UIInterfaceOrientationMask { allowed }
	public override var prefersStatusBarHidden: Bool { fullscreen }
	public override var prefersHomeIndicatorAutoHidden: Bool { fullscreen }

	func setOrientation(_ name: String) {
		switch name {
		case "any": allowed = .allButUpsideDown
		case "portrait": allowed = .portrait
		case "landscape": allowed = .landscape
		default: allowed = own
		}
		setNeedsUpdateOfSupportedInterfaceOrientations()
		// `any` waits for the device to be turned; the others turn the screen now
		if name != "any" { view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: allowed)) }
	}

	func setFullscreen(_ on: Bool) {
		fullscreen = on
		setNeedsStatusBarAppearanceUpdate()
		setNeedsUpdateOfHomeIndicatorAutoHidden()
	}
}
#endif
