#if os(iOS)
import UIKit

/// The veil behind an `overlay` panel: it paints the `scrim` color over the app and takes the tap that closes the overlay
/// (the panel is a sibling above it, so taps on the panel never reach this).
final class ScrimView: UIView {
	var onTap: (() -> Void)?
	var color: UIColor? = UIColor.black.withAlphaComponent(0.4) { didSet { backgroundColor = color ?? .clear } }

	override init(frame: CGRect) {
		super.init(frame: frame)
		backgroundColor = color
		addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
	}

	required init?(coder: NSCoder) { fatalError("not used") }

	@objc private func tapped() { onTap?() }
}

/// Where an `overlay` panel sits in its host (the app's content view): the constraints for each `edge`, inside the safe area and above the keyboard.
enum OverlayPlacement {
	/// The safe area, down to the keyboard while it shows. One guide per host.
	private static func visibleArea(of host: UIView) -> UILayoutGuide {
		let name = "svelte-appkit.visible"
		if let guide = host.layoutGuides.first(where: { $0.identifier == name }) { return guide }
		let guide = UILayoutGuide(), safe = host.safeAreaLayoutGuide
		guide.identifier = name
		host.addLayoutGuide(guide)
		NSLayoutConstraint.activate([
			guide.topAnchor.constraint(equalTo: safe.topAnchor),
			guide.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
			guide.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
			guide.bottomAnchor.constraint(equalTo: host.keyboardLayoutGuide.topAnchor)
		])
		return guide
	}

	static func constraints(panel: UIView, host: UIView, edge: String, x: CGFloat, y: CGFloat) -> [NSLayoutConstraint] {
		let guide = visibleArea(of: host)
		switch edge {
		case "left":
			return [panel.topAnchor.constraint(equalTo: guide.topAnchor), panel.bottomAnchor.constraint(equalTo: guide.bottomAnchor), panel.leadingAnchor.constraint(equalTo: guide.leadingAnchor)]
		case "right":
			return [panel.topAnchor.constraint(equalTo: guide.topAnchor), panel.bottomAnchor.constraint(equalTo: guide.bottomAnchor), panel.trailingAnchor.constraint(equalTo: guide.trailingAnchor)]
		case "top":
			return [panel.topAnchor.constraint(equalTo: guide.topAnchor), panel.leadingAnchor.constraint(equalTo: guide.leadingAnchor), panel.trailingAnchor.constraint(equalTo: guide.trailingAnchor)]
		case "bottom":
			return [panel.bottomAnchor.constraint(equalTo: guide.bottomAnchor), panel.leadingAnchor.constraint(equalTo: guide.leadingAnchor), panel.trailingAnchor.constraint(equalTo: guide.trailingAnchor)]
		case "top-left":
			return [panel.topAnchor.constraint(equalTo: guide.topAnchor, constant: y), panel.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: x)]
		case "top-right":
			return [panel.topAnchor.constraint(equalTo: guide.topAnchor, constant: y), panel.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -x)]
		default: // center
			return [panel.centerXAnchor.constraint(equalTo: guide.centerXAnchor), panel.centerYAnchor.constraint(equalTo: guide.centerYAnchor)]
		}
	}
}
#endif
