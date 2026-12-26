#if os(macOS)
import AppKit

/// What a view draws behind its content: background, border and rounded corners, on its layer.
/// Layers hold plain CGColors, so a view repaints when its appearance (light/dark) or size changes.
final class Paint {
	var background: NSColor?
	var hoverBackground: NSColor?
	var borderColor: NSColor?
	var borderWidth = 0.0
	var radius = 0.0

	var isEmpty: Bool { background == nil && hoverBackground == nil && borderWidth == 0 && radius == 0 }

	/// A large radius is a pill.
	func radius(in size: NSSize) -> Double { min(radius, min(size.width, size.height) / 2) }

	/// For describe(): the colors as drawn now.
	func description(in appearance: NSAppearance, hovered: Bool) -> String {
		var out = ""
		appearance.performAsCurrentDrawingAppearance {
			if let background { out += " background \(Self.hex(background))" }
			if hovered, let hoverBackground { out += " hover \(Self.hex(hoverBackground))" }
			if borderWidth > 0 { out += " border \(borderWidth) \(Self.hex(borderColor ?? .labelColor))" }
		}
		return out
	}

	private static func hex(_ color: NSColor) -> String {
		guard let c = color.usingColorSpace(.sRGB) else { return "?" }
		let parts = [c.redComponent, c.greenComponent, c.blueComponent] + (c.alphaComponent < 1 ? [c.alphaComponent] : [])
		return "#" + parts.map { String(format: "%02x", Int(($0 * 255).rounded())) }.joined()
	}
}

protocol PaintedView: NSView {
	var paint: Paint { get }
	var isHovered: Bool { get }
}

extension PaintedView {
	var isHovered: Bool { false }

	func repaint() {
		if !wantsLayer {
			guard !paint.isEmpty else { return }
			wantsLayer = true
		}
		guard let layer else { return }
		effectiveAppearance.performAsCurrentDrawingAppearance {
			layer.backgroundColor = ((isHovered ? paint.hoverBackground : nil) ?? paint.background)?.cgColor
			layer.borderColor = (paint.borderColor ?? .labelColor).cgColor
		}
		layer.borderWidth = paint.borderWidth
		// Before the first layout there is no size to clamp to: layout() repaints.
		layer.cornerRadius = bounds.isEmpty ? 0 : paint.radius(in: bounds.size)
	}
}

/// A stack whose coordinates start at the top, like a page.
final class BoxView: NSStackView, PaintedView {
	let paint = Paint()
	/// `sortable`: drag a child to reorder (see Sortable.swift).
	var sortable: Sortable?
	/// A box with an `onclick`: a click that reaches it (a button or field inside takes its own).
	var onClick: (() -> Void)?

	override var isFlipped: Bool { true }

	override func mouseDown(with event: NSEvent) {
		if let onClick { onClick() } else { super.mouseDown(with: event) }
	}

	override func acceptsFirstMouse(for event: NSEvent?) -> Bool { onClick != nil }

	override func layout() {
		super.layout()
		repaint()
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		repaint()
	}
}

/// `button`: the system's push button, or (`styled`) its title on the painted background.
final class NodeButton: NSButton, PaintedView {
	let paint = Paint()
	var nodeId = 0

	/// NSButton draws an attributed title when it has one: kept in step with the text and its style.
	var label = "" { didSet { updateTitle() } }
	var styled = false {
		didSet {
			isBordered = !styled
			// Like the system's button: its own height, whatever its neighbours' in a row.
			setContentHuggingPriority(.defaultHigh, for: .vertical)
			focusRingType = .default
			updateTitle()
			updateTrackingAreas()
		}
	}
	var padding = NSEdgeInsets() { didSet { invalidateIntrinsicContentSize() } }
	var textSize: Double? { didSet { updateTitle() } }
	var textWeight: NSFont.Weight? { didSet { updateTitle() } }
	var textColor: NSColor? { didSet { updateTitle() } }

	private func updateTitle() {
		title = label
		if styled {
			let style = NSMutableParagraphStyle()
			style.alignment = .center
			attributedTitle = NSAttributedString(string: label, attributes: [
				.font: NSFont.systemFont(ofSize: textSize ?? NSFont.systemFontSize, weight: textWeight ?? .regular),
				.foregroundColor: textColor ?? .labelColor,
				.paragraphStyle: style
			])
		}
		invalidateIntrinsicContentSize()
		needsDisplay = true
	}

	override var intrinsicContentSize: NSSize {
		guard styled else { return super.intrinsicContentSize }
		let text = attributedTitle.size()
		return NSSize(width: ceil(text.width) + padding.left + padding.right,
					  height: ceil(text.height) + padding.top + padding.bottom)
	}

	/// The system's bezel has margins around its visible edge; a painted button is its frame.
	override var alignmentRectInsets: NSEdgeInsets { styled ? NSEdgeInsets() : super.alignmentRectInsets }

	override func draw(_ dirtyRect: NSRect) {
		guard styled else { return super.draw(dirtyRect) }
		// Drawn here rather than by the cell, which grays a disabled title on top of its `opacity`.
		let size = attributedTitle.size()
		let x = padding.left + (bounds.width - padding.left - padding.right - size.width) / 2
		let top = isFlipped ? padding.top : padding.bottom
		let y = top + (bounds.height - padding.top - padding.bottom - size.height) / 2
		attributedTitle.draw(at: NSPoint(x: x, y: y))
	}

	override var focusRingMaskBounds: NSRect { styled ? bounds : super.focusRingMaskBounds }

	override func drawFocusRingMask() {
		guard styled else { return super.drawFocusRingMask() }
		let radius = paint.radius(in: bounds.size)
		NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
	}

	// Feedback: the hover color under the pointer, dimmed while pressed.

	var hovered = false { didSet { if hovered != oldValue { repaint() } } }
	var isHovered: Bool { hovered && isEnabled }
	override var isEnabled: Bool { didSet { repaint() } }
	private var hoverArea: NSTrackingArea?

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		if let hoverArea { removeTrackingArea(hoverArea) }
		hoverArea = nil
		guard styled else { return }
		let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
		addTrackingArea(area)
		hoverArea = area
	}

	override func mouseEntered(with event: NSEvent) { hovered = true }
	override func mouseExited(with event: NSEvent) { hovered = false }

	override func mouseDown(with event: NSEvent) {
		guard styled, isEnabled else { return super.mouseDown(with: event) }
		layer?.opacity = Float(alphaValue * 0.75)
		super.mouseDown(with: event) // returns when the mouse is released
		layer?.opacity = Float(alphaValue)
	}

	override func layout() {
		super.layout()
		repaint()
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		repaint()
		needsDisplay = true
	}
}

/// `text` and bare text: a wrapping label that can have padding and a background (chips, badges).
final class NodeLabel: NSTextField, PaintedView {
	let paint = Paint()

	/// Text fields overhang their layout frame a little; a painted one is its frame.
	override var alignmentRectInsets: NSEdgeInsets { paint.isEmpty ? super.alignmentRectInsets : NSEdgeInsets() }

	override class var cellClass: AnyClass? {
		get { PaddedCell.self }
		set {}
	}

	override func layout() {
		super.layout()
		repaint()
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		repaint()
	}
}

/// `input`: the system's bezeled field, or (`styled`) its text on the painted background.
final class NodeTextField: NSTextField, PaintedView {
	let paint = Paint()
	var nodeId = 0

	override class var cellClass: AnyClass? {
		get { PaddedCell.self }
		set {}
	}

	var styled = false {
		didSet {
			isBezeled = !styled
			drawsBackground = !styled
			invalidateIntrinsicContentSize()
		}
	}
	override var alignmentRectInsets: NSEdgeInsets { styled ? NSEdgeInsets() : super.alignmentRectInsets }

	var placeholderText: String? { didSet { updatePlaceholder() } }
	var placeholderColor: NSColor? { didSet { updatePlaceholder() } }
	override var font: NSFont? { didSet { updatePlaceholder() } }

	private func updatePlaceholder() {
		guard let placeholderColor, let placeholderText else {
			placeholderAttributedString = nil
			placeholderString = placeholderText
			return
		}
		placeholderAttributedString = NSAttributedString(string: placeholderText, attributes: [
			.foregroundColor: placeholderColor,
			.font: font ?? .systemFont(ofSize: NSFont.systemFontSize)
		])
	}

	override var focusRingMaskBounds: NSRect { styled ? bounds : super.focusRingMaskBounds }

	override func drawFocusRingMask() {
		guard styled else { return super.drawFocusRingMask() }
		let radius = paint.radius(in: bounds.size)
		NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
	}

	override func layout() {
		super.layout()
		repaint()
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		repaint()
	}
}

// MARK: - Padding inside text fields

protocol Padded: AnyObject {
	var padding: NSEdgeInsets { get set }
}

extension Padded {
	/// Text fields are flipped: `top` is at the rectangle's origin.
	func inset(_ rect: NSRect) -> NSRect {
		NSRect(x: rect.minX + padding.left, y: rect.minY + padding.top,
			   width: max(0, rect.width - padding.left - padding.right),
			   height: max(0, rect.height - padding.top - padding.bottom))
	}

	func outset(_ size: NSSize) -> NSSize {
		NSSize(width: size.width + padding.left + padding.right, height: size.height + padding.top + padding.bottom)
	}
}

final class PaddedCell: NSTextFieldCell, Padded {
	var padding = NSEdgeInsets()

	override func drawingRect(forBounds rect: NSRect) -> NSRect { super.drawingRect(forBounds: inset(rect)) }
	override func cellSize(forBounds rect: NSRect) -> NSSize { outset(super.cellSize(forBounds: inset(rect))) }

	// While editing, the field editor is placed by these, not by drawingRect.
	override func edit(withFrame rect: NSRect, in view: NSView, editor: NSText, delegate: Any?, event: NSEvent?) {
		super.edit(withFrame: inset(rect), in: view, editor: editor, delegate: delegate, event: event)
	}

	override func select(withFrame rect: NSRect, in view: NSView, editor: NSText, delegate: Any?, start: Int, length: Int) {
		super.select(withFrame: inset(rect), in: view, editor: editor, delegate: delegate, start: start, length: length)
	}
}

final class PaddedSecureCell: NSSecureTextFieldCell, Padded {
	var padding = NSEdgeInsets()

	override func drawingRect(forBounds rect: NSRect) -> NSRect { super.drawingRect(forBounds: inset(rect)) }
	override func cellSize(forBounds rect: NSRect) -> NSSize { outset(super.cellSize(forBounds: inset(rect))) }

	// While editing, the field editor is placed by these, not by drawingRect.
	override func edit(withFrame rect: NSRect, in view: NSView, editor: NSText, delegate: Any?, event: NSEvent?) {
		super.edit(withFrame: inset(rect), in: view, editor: editor, delegate: delegate, event: event)
	}

	override func select(withFrame rect: NSRect, in view: NSView, editor: NSText, delegate: Any?, start: Int, length: Int) {
		super.select(withFrame: inset(rect), in: view, editor: editor, delegate: delegate, start: start, length: length)
	}
}
#endif
