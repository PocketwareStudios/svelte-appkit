#if os(iOS)
import UIKit

/// What a view draws behind its content: background, border and rounded corners. The counterpart of
/// SvelteAppKit/Paint.swift. UIColors follow light/dark by themselves, except in a layer's border:
/// views repaint when the theme or their size changes.
final class Paint {
	var background: UIColor?
	/// There's no pointer to hover with: shown while a button is pressed.
	var hoverBackground: UIColor?
	var borderColor: UIColor?
	var borderWidth = 0.0
	var radius = 0.0

	/// For describe(): the colors as drawn now.
	func description(in traits: UITraitCollection, pressed: Bool) -> String {
		var out = ""
		if let background { out += " background \(Self.hex(background, traits))" }
		if pressed, let hoverBackground { out += " hover \(Self.hex(hoverBackground, traits))" }
		if borderWidth > 0 { out += " border \(borderWidth) \(Self.hex(borderColor ?? .label, traits))" }
		return out
	}

	private static func hex(_ color: UIColor, _ traits: UITraitCollection) -> String {
		var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
		color.resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a)
		return "#" + ([r, g, b] + (a < 1 ? [a] : [])).map { String(format: "%02x", Int(($0 * 255).rounded())) }.joined()
	}
}

protocol PaintedView: UIView {
	var paint: Paint { get }
	var isPressed: Bool { get }
}

extension PaintedView {
	var isPressed: Bool { false }

	func repaint() {
		backgroundColor = (isPressed ? paint.hoverBackground : nil) ?? paint.background ?? .clear // not nil: a UILabel would draw black
		layer.borderWidth = paint.borderWidth
		layer.borderColor = (paint.borderColor ?? .label).resolvedColor(with: traitCollection).cgColor
		// A large radius is a pill. Before the first layout there is no size: layoutSubviews repaints.
		layer.cornerRadius = min(paint.radius, min(bounds.width, bounds.height) / 2)
		if paint.radius > 0 { clipsToBounds = true }
	}

	@MainActor func repaintOnThemeChange() {
		registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: Self, _: UITraitCollection) in view.repaint() }
	}
}

/// A tap recognizer that calls a closure.
final class TapGesture: UITapGestureRecognizer {
	private let handler: () -> Void

	init(_ handler: @escaping () -> Void) {
		self.handler = handler
		super.init(target: nil, action: nil)
		addTarget(self, action: #selector(fire))
	}

	@objc private func fire() { handler() }

	/// What a tap does (the self-test taps without a finger).
	func trigger() { handler() }
}

/// `box`, and the column of a `scroll`.
final class BoxView: UIStackView, PaintedView {
	/// The equal shares of its growing children.
	var shares: [NSLayoutConstraint] = []
	let paint = Paint()
	/// `justify`: where the children go when none of them grows.
	var justify: String?
	/// `sortable`: drag a child to reorder (see Sortable.swift).
	var sortable: Sortable?
	/// A box with an `onclick`: a tap that reaches it (a button or field inside takes its own).
	var tap: TapGesture?

	init() {
		super.init(frame: .zero)
		axis = .vertical
		alignment = .fill
		repaintOnThemeChange()
	}

	required init(coder: NSCoder) { fatalError("not used") }

	override func layoutSubviews() {
		super.layoutSubviews()
		repaint()
	}
}

/// `button`: the system's gray button, or (`styled`) its title on the painted background.
final class NodeButton: UIButton, PaintedView {
	let paint = Paint()

	var label = "" { didSet { update() } }
	var styled = false { didSet { update() } }
	var padding = UIEdgeInsets.zero { didSet { update() } }
	var textSize: Double? { didSet { update() } }
	var textWeight: UIFont.Weight? { didSet { update() } }
	var textColor: UIColor? { didSet { update() } }
	var opacity = 1.0 { didSet { showState() } }

	init() {
		super.init(frame: .zero)
		update()
		repaintOnThemeChange()
	}

	required init?(coder: NSCoder) { fatalError("not used") }

	private func update() {
		guard styled else {
			var config = UIButton.Configuration.gray()
			config.title = label
			configuration = config
			return
		}
		var config = UIButton.Configuration.plain()
		config.contentInsets = NSDirectionalEdgeInsets(
			top: padding.top, leading: padding.left, bottom: padding.bottom, trailing: padding.right)
		config.titleLineBreakMode = .byTruncatingTail // one line
		config.background.backgroundColor = .clear
		// A transformer, because the configuration has its own colors for each state (gray when disabled).
		let font = UIFont.systemFont(ofSize: textSize ?? UIFont.buttonFontSize, weight: textWeight ?? .regular)
		let color = textColor ?? .label
		config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
			var out = attributes
			out.font = font
			out.foregroundColor = color
			return out
		}
		config.title = label
		configuration = config
	}

	/// A point wider than UIKit says: placed on the pixel grid a fraction narrower, the title was cut ("Mu…").
	override var intrinsicContentSize: CGSize {
		let size = super.intrinsicContentSize
		return CGSize(width: size.width.rounded(.up) + 1, height: size.height)
	}

	var isPressed: Bool { isHighlighted && isEnabled }
	override var isHighlighted: Bool { didSet { showState() } }
	override var isEnabled: Bool { didSet { showState() } }

	private func showState() {
		repaint()
		alpha = opacity * (styled && isPressed ? 0.75 : 1)
	}

	override func layoutSubviews() {
		super.layoutSubviews()
		repaint()
	}
}

/// `text` and bare text: a wrapping label that can have padding and a background (chips, badges).
final class NodeLabel: UILabel, PaintedView {
	let paint = Paint()
	var padding = UIEdgeInsets.zero {
		didSet {
			invalidateIntrinsicContentSize()
			setNeedsDisplay()
		}
	}

	init() {
		super.init(frame: .zero)
		numberOfLines = 0
		preferredMaxLayoutWidth = 100_000 // see intrinsicContentSize
		font = .systemFont(ofSize: 17)
		repaintOnThemeChange()
	}

	required init?(coder: NSCoder) { fatalError("not used") }

	/// The width of the text on one line, and the height it takes at the width it got: with a width of its own
	/// (preferredMaxLayoutWidth), UIStackView doesn't give texts side by side equal widths (its
	/// "text-width-disambiguation", above their compression resistance: short words wrapped, buttons stretched).
	/// In whole points: placed on the pixel grid a fraction narrower, the text wrapped.
	override var intrinsicContentSize: CGSize {
		let line = super.intrinsicContentSize
		let width = bounds.width > 0 && bounds.width < line.width ? bounds.width : line.width
		let height = textRect(forBounds: CGRect(x: 0, y: 0, width: width.rounded(.up), height: .greatestFiniteMagnitude), limitedToNumberOfLines: numberOfLines).height
		return CGSize(width: line.width.rounded(.up), height: max(height, text?.isEmpty == false ? 0 : line.height).rounded(.up))
	}

	private var laidOutWidth: CGFloat = 0

	override func textRect(forBounds bounds: CGRect, limitedToNumberOfLines lines: Int) -> CGRect {
		let text = super.textRect(forBounds: bounds.inset(by: padding), limitedToNumberOfLines: lines)
		return text.inset(by: UIEdgeInsets(top: -padding.top, left: -padding.left, bottom: -padding.bottom, right: -padding.right))
	}

	override func drawText(in rect: CGRect) { super.drawText(in: rect.inset(by: padding)) }

	override func layoutSubviews() {
		super.layoutSubviews()
		if bounds.width != laidOutWidth {
			laidOutWidth = bounds.width
			invalidateIntrinsicContentSize() // another width, another height
		}
		repaint()
	}
}

/// `input`: the system's rounded field, or (`styled`) its text on the painted background.
final class NodeField: UITextField, PaintedView {
	let paint = Paint()
	var styled = false {
		didSet {
			borderStyle = styled ? .none : .roundedRect
			repaint()
			invalidateIntrinsicContentSize()
		}
	}
	var padding = UIEdgeInsets.zero { didSet { invalidateIntrinsicContentSize() } }
	var placeholderText: String? { didSet { updatePlaceholder() } }
	var placeholderColor: UIColor? { didSet { updatePlaceholder() } }

	init() {
		super.init(frame: .zero)
		borderStyle = .roundedRect
		repaintOnThemeChange()
	}

	required init?(coder: NSCoder) { fatalError("not used") }

	private func updatePlaceholder() {
		if let placeholderText, let placeholderColor {
			attributedPlaceholder = NSAttributedString(string: placeholderText, attributes: [.foregroundColor: placeholderColor])
		} else {
			attributedPlaceholder = nil
			placeholder = placeholderText
		}
	}

	override func textRect(forBounds bounds: CGRect) -> CGRect { super.textRect(forBounds: bounds.inset(by: padding)) }
	override func editingRect(forBounds bounds: CGRect) -> CGRect { super.editingRect(forBounds: bounds.inset(by: padding)) }

	override var intrinsicContentSize: CGSize {
		let size = super.intrinsicContentSize
		guard styled, let font else { return size }
		return CGSize(width: size.width + padding.left + padding.right, height: ceil(font.lineHeight) + padding.top + padding.bottom)
	}

	override func layoutSubviews() {
		super.layoutSubviews()
		// The system's field draws its own background: only touch it when there's something to paint.
		if styled || paint.background != nil || paint.borderWidth > 0 || paint.radius > 0 { repaint() }
	}
}
#endif
