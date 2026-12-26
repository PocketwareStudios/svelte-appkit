#if os(macOS)
import AppKit

/// The veil behind an `overlay` panel: it paints the `scrim` color over the window's content and takes the
/// click that closes the overlay (the panel itself is a sibling above it, so clicks on the panel never reach this).
final class ScrimView: NSView {
	var onClick: (() -> Void)?
	var color: NSColor? = NSColor.black.withAlphaComponent(0.4) { didSet { updateLayer() } }

	override init(frame: NSRect) {
		super.init(frame: frame)
		wantsLayer = true
		updateLayer()
	}

	required init?(coder: NSCoder) { fatalError("not used") }

	override var wantsUpdateLayer: Bool { true }

	override func updateLayer() {
		layer?.backgroundColor = color?.cgColor
	}

	override func mouseDown(with event: NSEvent) {
		onClick?()
	}

	override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Where an `overlay` panel sits in its host (the window's content view): the constraints for each `edge`.
enum OverlayPlacement {
	static func constraints(panel: NSView, host: NSView, edge: String, x: CGFloat, y: CGFloat) -> [NSLayoutConstraint] {
		switch edge {
		case "left":
			return [panel.topAnchor.constraint(equalTo: host.topAnchor), panel.bottomAnchor.constraint(equalTo: host.bottomAnchor), panel.leadingAnchor.constraint(equalTo: host.leadingAnchor)]
		case "right":
			return [panel.topAnchor.constraint(equalTo: host.topAnchor), panel.bottomAnchor.constraint(equalTo: host.bottomAnchor), panel.trailingAnchor.constraint(equalTo: host.trailingAnchor)]
		case "top":
			return [panel.topAnchor.constraint(equalTo: host.topAnchor), panel.leadingAnchor.constraint(equalTo: host.leadingAnchor), panel.trailingAnchor.constraint(equalTo: host.trailingAnchor)]
		case "bottom":
			return [panel.bottomAnchor.constraint(equalTo: host.bottomAnchor), panel.leadingAnchor.constraint(equalTo: host.leadingAnchor), panel.trailingAnchor.constraint(equalTo: host.trailingAnchor)]
		case "top-left":
			return [panel.topAnchor.constraint(equalTo: host.topAnchor, constant: y), panel.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: x)]
		case "top-right":
			return [panel.topAnchor.constraint(equalTo: host.topAnchor, constant: y), panel.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -x)]
		default: // center
			return [panel.centerXAnchor.constraint(equalTo: host.centerXAnchor), panel.centerYAnchor.constraint(equalTo: host.centerYAnchor)]
		}
	}
}
#endif
