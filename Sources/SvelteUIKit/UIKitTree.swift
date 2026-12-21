#if os(iOS)
import SvelteNativeCore
import UIKit

/// The iOS view layer: one UIKit view per node id (see SvelteNativeCore/NativeOps.swift).
///
/// - `root` (id 0) and `box`: UIStackView — direction, gap, padding, align, background, radius
/// - `scroll`: UIScrollView around a column stack — direction (`row`: scrolls horizontally), gap, padding,
///   align (needs grow or height)
/// - `select`: NodeSelect (a UIButton showing a UIMenu) — options (JSON array of strings), value, disabled;
///   fires `change` (`value`)
/// - `text` / `label`: UILabel (wrapping) — size, weight, color
/// - `button`: UIButton (gray configuration) — disabled; fires `click`
/// - `input`: UITextField — value, placeholder, type (`password`, `email`); fires `input` and
///   `submit` (Return)
/// - `slider`: UISlider — value, min, max, step, disabled; fires `input` (dragging) and `change` (released)
/// - `toggle`: UISwitch — checked, disabled; fires `change` (`checked`)
/// - `img`: UIImageView — src, alt, fit, radius, width, height; fires `load` and `error`
/// - any: grow, width, height
final class UIKitTree: NativeTree {
	private(set) var views: [Int: UIView] = [:]
	private var kinds: [Int: String] = [:]
	private var ids: [ObjectIdentifier: Int] = [:]
	private var grows: Set<Int> = []
	/// Each non-growing stack child's weak "fit your content" size constraint (see applyGrow).
	private var fits: [ObjectIdentifier: NSLayoutConstraint] = [:]
	private var crossAlign: [Int: String] = [:]
	private var sizeConstraints: [Int: [String: NSLayoutConstraint]] = [:]
	private var fonts: [Int: (size: CGFloat, weight: UIFont.Weight)] = [:]
	/// Set once the JS runtime exists (events go back through it).
	var onEvent: ((Int, String, [String: Any]) -> Void)?

	init(root: UIStackView) {
		views[0] = root
		kinds[0] = "root"
		ids[ObjectIdentifier(root)] = 0
	}

	/// The stack holding a container's children: the view itself for a box, the column of a scroll.
	private func stack(for id: Int) -> UIStackView? {
		views[id] as? UIStackView ?? (views[id] as? ScrollBox)?.column
	}

	func create(_ id: Int, kind: String) {
		let view: UIView
		switch kind {
		case "scroll":
			let scroll = ScrollBox()
			ids[ObjectIdentifier(scroll.column)] = id // so its children find their parent's id
			view = scroll
		case "text", "label":
			let label = UILabel()
			label.numberOfLines = 0
			label.font = .systemFont(ofSize: 17)
			view = label
		case "button":
			let button = UIButton(configuration: .gray())
			button.addAction(UIAction { [unowned self] _ in onEvent?(id, "click", [:]) }, for: .primaryActionTriggered)
			view = button
		case "img":
			view = ImageBox()
		case "slider":
			let slider = NodeSlider()
			slider.minimumValue = 0
			slider.maximumValue = 100
			// Continuous while dragging: snap to `step`, then `input` when the value changed.
			slider.addAction(UIAction { [unowned self, unowned slider] _ in
				let value = slider.snap(Double(slider.value))
				slider.value = Float(value)
				slider.wanted = value
				guard value != slider.lastSent else { return }
				slider.lastSent = value
				onEvent?(id, "input", ["value": value])
			}, for: .valueChanged)
			slider.addAction(UIAction { [unowned self, unowned slider] _ in
				onEvent?(id, "change", ["value": Double(slider.value)])
			}, for: [.touchUpInside, .touchUpOutside, .touchCancel])
			view = slider
		case "select":
			let select = NodeSelect()
			select.onChange = { [unowned self] value in onEvent?(id, "change", ["value": value]) }
			view = select
		case "toggle":
			let toggle = UISwitch()
			toggle.addAction(UIAction { [unowned self, unowned toggle] _ in
				onEvent?(id, "change", ["checked": toggle.isOn])
			}, for: .valueChanged)
			view = toggle
		case "input":
			let field = UITextField()
			field.borderStyle = .roundedRect
			field.returnKeyType = .done
			field.addAction(UIAction { [unowned self, unowned field] _ in
				onEvent?(id, "input", ["value": field.text ?? ""])
			}, for: .editingChanged)
			field.addAction(UIAction { [unowned self, unowned field] _ in
				onEvent?(id, "submit", ["value": field.text ?? ""])
			}, for: .primaryActionTriggered)
			view = field
		default: // box, and unknown tags
			let stack = UIStackView()
			stack.axis = .vertical
			stack.alignment = .fill
			view = stack
		}
		view.translatesAutoresizingMaskIntoConstraints = false
		views[id] = view
		kinds[id] = kind
		ids[ObjectIdentifier(view)] = id
	}

	func release(_ id: Int) {
		guard let view = views.removeValue(forKey: id) else { return }
		if let scroll = view as? ScrollBox { ids[ObjectIdentifier(scroll.column)] = nil }
		view.removeFromSuperview() // also removes it from a stack's arranged subviews
		ids[ObjectIdentifier(view)] = nil
		fits.removeValue(forKey: ObjectIdentifier(view))?.isActive = false
		kinds[id] = nil
		grows.remove(id)
		crossAlign[id] = nil
		sizeConstraints[id] = nil
		fonts[id] = nil
	}

	func setText(_ id: Int, _ text: String) {
		switch views[id] {
		case let label as UILabel: label.text = text
		case let button as UIButton: button.configuration?.title = text
		default: break
		}
	}

	func setChildren(_ id: Int, _ children: [Int]) {
		guard let stack = stack(for: id) else { return }
		let wanted = children.compactMap { views[$0] }
		if stack.arrangedSubviews.filter({ !($0 is Spacer) }) != wanted {
			for view in stack.arrangedSubviews { view.removeFromSuperview() }
			for view in wanted { stack.addArrangedSubview(view) }
		}
		applyGrow(stack)
	}

	/// `grow`: the element takes the free space along the stack's axis. UIStackView always fills
	/// its axis, so when no child grows, an invisible spacer at the end takes the free space instead
	/// (children keep their natural size, like NSStackView and CSS flexbox).
	///
	/// Hugging priorities alone don't decide it: a child that is itself a stack (or a scroll) has no
	/// intrinsic size, and a box holds its own spacer, so it can stretch as easily as a growing
	/// sibling, and UIKit picked the first one. Each non-growing child also gets a weak constraint
	/// to size 0 along the axis (priority 3: below any content's compression resistance, so it only
	/// shrinks the child to its content); growing children don't, so they take the free space.
	private func applyGrow(_ stack: UIStackView) {
		var anyGrows = false
		for view in stack.arrangedSubviews {
			guard let childId = ids[ObjectIdentifier(view)] else { continue }
			let grows = grows.contains(childId)
			anyGrows = anyGrows || grows
			// 999, not 750: UIButton's own layout outweighs 750, and it would stretch instead.
			view.setContentHuggingPriority(grows ? .init(1) : .init(999), for: stack.axis)
			fits.removeValue(forKey: ObjectIdentifier(view))?.isActive = false
			if !grows {
				let fit = stack.axis == .vertical
					? view.heightAnchor.constraint(equalToConstant: 0)
					: view.widthAnchor.constraint(equalToConstant: 0)
				fit.priority = .init(3)
				fit.isActive = true
				fits[ObjectIdentifier(view)] = fit
			}
		}
		let spacer = stack.arrangedSubviews.first { $0 is Spacer }
		if anyGrows {
			spacer?.removeFromSuperview()
		} else if spacer == nil || stack.arrangedSubviews.last !== spacer {
			spacer?.removeFromSuperview()
			let filler = Spacer()
			filler.setContentHuggingPriority(.init(1), for: stack.axis)
			filler.setContentCompressionResistancePriority(.init(1), for: stack.axis)
			stack.addArrangedSubview(filler)
		}
	}

	func setAttribute(_ id: Int, _ name: String, _ value: AttributeValue) {
		guard let view = views[id] else { return }
		switch name {
		case "grow":
			if value.isOn { grows.insert(id) } else { grows.remove(id) }
			if let parent = view.superview as? UIStackView { applyGrow(parent) }
			return
		case "width", "height":
			setSize(id, view, name, value.number)
			return
		case "background":
			view.backgroundColor = value.string.flatMap(Self.color)
			return
		case "radius":
			view.layer.cornerRadius = value.number ?? 0
			view.clipsToBounds = true
			return
		default: break
		}

		if let stack = stack(for: id) {
			switch name {
			case "direction":
				stack.axis = value.string == "row" ? .horizontal : .vertical
				(view as? ScrollBox)?.setHorizontal(value.string == "row")
				applyAlignment(id, stack)
				applyGrow(stack)
			case "gap": stack.spacing = value.number ?? 0
			case "stick": (view as? ScrollBox)?.stickToEnd = value.string == "end"
			case "padding":
				let p = value.number ?? 0
				stack.isLayoutMarginsRelativeArrangement = true
				stack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: p, leading: p, bottom: p, trailing: p)
			case "align":
				crossAlign[id] = value.string
				applyAlignment(id, stack)
			default: break
			}
			return
		}

		switch view {
		case let slider as NodeSlider:
			switch name {
			case "value": slider.wanted = value.number ?? 0
			case "min": slider.minimumValue = Float(value.number ?? 0)
			case "max": slider.maximumValue = Float(value.number ?? 100)
			case "step": slider.step = value.number ?? 0
			case "disabled": slider.isEnabled = !value.isOn
			default: break
			}
			slider.value = Float(slider.wanted) // re-clamped to the (possibly new) range
		case let select as NodeSelect:
			switch name {
			case "options":
				let data = value.string?.data(using: .utf8)
				let array = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [Any] } ?? []
				select.options = array.map { "\($0)" }
			case "value": select.wanted = value.string
			case "disabled": select.isEnabled = !value.isOn
			default: break
			}
			select.sync()
		case let toggle as UISwitch:
			switch name {
			case "checked": toggle.setOn(value.isOn, animated: toggle.window != nil)
			case "disabled": toggle.isEnabled = !value.isOn
			default: break
			}
		case let box as ImageBox:
			switch name {
			case "src": loadImage(id, box, value.string)
			case "fit":
				box.contentMode = switch value.string {
				case "cover": .scaleAspectFill
				case "fill": .scaleToFill
				default: .scaleAspectFit
				}
			case "alt":
				box.isAccessibilityElement = value.string != nil
				box.accessibilityTraits = .image
				box.accessibilityLabel = value.string
			default: break
			}
		case let button as UIButton:
			if name == "disabled" { button.isEnabled = !value.isOn }
		case let field as UITextField:
			switch name {
			case "value":
				let text = value.string ?? ""
				if field.text != text { field.text = text } // don't move the caret needlessly
			case "placeholder": field.placeholder = value.string
			case "type":
				let type = value.string ?? "text"
				field.isSecureTextEntry = type == "password"
				field.keyboardType = type == "email" ? .emailAddress : .default
				field.textContentType = type == "password" ? .password : type == "email" ? .emailAddress : nil
				let plain = type == "password" || type == "email"
				field.autocapitalizationType = plain ? .none : .sentences
				field.autocorrectionType = plain ? .no : .default
				field.spellCheckingType = plain ? .no : .default
			default: break
			}
		case let label as UILabel:
			var font = fonts[id] ?? (17, .regular)
			switch name {
			case "size": font.size = value.number ?? 17
			case "weight": font.weight = Self.weight(value.string)
			case "color": label.textColor = value.string.flatMap(Self.color) ?? .label
			default: return
			}
			fonts[id] = font
			label.font = .systemFont(ofSize: font.size, weight: font.weight)
		default: break
		}
	}

	/// Cross-axis alignment; default: fill in a column, center in a row (UIStackView has fill).
	private func applyAlignment(_ id: Int, _ stack: UIStackView) {
		let horizontal = stack.axis == .horizontal
		switch (crossAlign[id], horizontal) {
		case ("start", false): stack.alignment = .leading
		case ("start", true): stack.alignment = .top
		case ("center", _): stack.alignment = .center
		case ("end", false): stack.alignment = .trailing
		case ("end", true): stack.alignment = .bottom
		case ("fill", _): stack.alignment = .fill
		case (_, true): stack.alignment = .center
		default: stack.alignment = .fill
		}
	}

	/// Loads `src` into the image view, then fires `load` (with the natural size, in pixels) or `error`.
	/// A load that finishes after `src` changed again (or after the view was released) is dropped.
	private func loadImage(_ id: Int, _ box: ImageBox, _ src: String?) {
		box.src = src
		box.image = nil
		guard let src, !src.isEmpty else {
			box.state = "empty"
			return
		}
		box.state = "loading"
		ImageLoader.shared.load(src) { [weak self, weak box] data in
			guard let self, let box, box.src == src, views[id] === box else { return }
			if let data, let image = UIImage(data: data), let cg = image.cgImage {
				box.image = image
				box.state = "loaded \(cg.width)×\(cg.height)"
				onEvent?(id, "load", ["naturalWidth": cg.width, "naturalHeight": cg.height])
			} else {
				box.state = "failed"
				onEvent?(id, "error", [:])
			}
		}
	}

	private func setSize(_ id: Int, _ view: UIView, _ name: String, _ value: Double?) {
		var constraints = sizeConstraints[id] ?? [:]
		constraints.removeValue(forKey: name)?.isActive = false
		if let value {
			let anchor = name == "width" ? view.widthAnchor : view.heightAnchor
			let constraint = anchor.constraint(equalToConstant: value)
			constraint.isActive = true
			constraints[name] = constraint
		}
		sizeConstraints[id] = constraints
	}

	static func color(_ value: String) -> UIColor? {
		switch value {
		case "secondary": return .secondaryLabel
		case "accent": return .tintColor
		case "label": return .label
		default:
			guard let c = parseHexColor(value) else { return nil }
			return UIColor(red: c.red, green: c.green, blue: c.blue, alpha: c.alpha)
		}
	}

	static func weight(_ value: String?) -> UIFont.Weight {
		switch value {
		case "medium": return .medium
		case "semibold": return .semibold
		case "bold": return .bold
		default: return .regular
		}
	}

	// MARK: - Debug

	func describe() -> String { describe(views[0]!, depth: 0) }

	private func describe(_ view: UIView, depth: Int) -> String {
		let kind = ids[ObjectIdentifier(view)].flatMap { kinds[$0] } ?? "?"
		let f = view.frame
		var line = String(repeating: "  ", count: depth) + "<\(kind)> [\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))×\(Int(f.height))]"
		switch view {
		case let slider as UISlider: line += " value \(formatSliderValue(Double(slider.value)))"
		case let toggle as UISwitch: line += toggle.isOn ? " checked" : " unchecked"
		case let box as ImageBox: line += " \(box.state)"
		case let select as NodeSelect: line += " \"\(select.selected ?? "")\""
		case let button as UIButton: line += " \"\(button.configuration?.title ?? "")\""
		case let field as UITextField where field.isSecureTextEntry:
			line += " \"\(String(repeating: "•", count: field.text?.count ?? 0))\" password"
		case let field as UITextField: line += " \"\(field.text ?? "")\""
		case let label as UILabel: line += " \"\(label.text ?? "")\""
		default: break
		}
		var out = line + "\n"
		if let scroll = view as? ScrollBox {
			out.removeLast() // the newline: add the content size to the scroll's line
			out += " content \(Int(scroll.contentSize.height)) at \(Int(scroll.contentOffset.y))\n"
		}
		if let stack = (view as? UIStackView) ?? (view as? ScrollBox)?.column {
			for child in stack.arrangedSubviews where !(child is Spacer) { out += describe(child, depth: depth + 1) }
		}
		return out
	}
}

/// Takes a stack's free space when none of its children has `grow`.
private final class Spacer: UIView {}

/// `slider`: a UISlider that snaps to `step` and keeps the value JS asked for (re-applied when
/// min/max change, since UISlider clamps on set).
final class NodeSlider: UISlider {
	var step = 0.0
	var wanted = 0.0
	var lastSent: Double?

	func snap(_ value: Double) -> Double {
		guard step > 0 else { return value }
		let low = Double(minimumValue), high = Double(maximumValue)
		return min(high, max(low, low + ((value - low) / step).rounded() * step))
	}
}

/// `img`: a UIImageView that remembers its `src` and load state; its natural size is the image's,
/// until `width`/`height` say otherwise.
final class ImageBox: UIImageView {
	var src: String?
	/// For describe(): empty, loading, loaded W×H, failed.
	var state = "empty"

	init() {
		super.init(frame: .zero)
		contentMode = .scaleAspectFit
		clipsToBounds = true
	}

	required init?(coder: NSCoder) { fatalError("not used") }
}

/// `select`: a button that shows the selected option and opens a menu of the options (the menu
/// updates the title itself, `changesSelectionAsPrimaryAction`).
final class NodeSelect: UIButton {
	var options: [String] = []
	var wanted: String?
	var onChange: ((String) -> Void)?
	private(set) var selected: String?

	init() {
		super.init(frame: .zero)
		configuration = .gray()
		showsMenuAsPrimaryAction = true
		changesSelectionAsPrimaryAction = true
	}

	required init?(coder: NSCoder) { fatalError("not used") }

	/// Rebuilds the menu with `wanted` checked (the first option when it isn't one).
	func sync() {
		let current = wanted.flatMap { options.contains($0) ? $0 : nil } ?? options.first
		selected = current
		menu = UIMenu(children: options.map { title in
			UIAction(title: title, state: title == current ? .on : .off) { [weak self] _ in self?.choose(title) }
		})
	}

	/// What picking an option in the menu does.
	func choose(_ title: String) {
		wanted = title
		selected = title
		onChange?(title)
	}
}

/// `scroll`: a UIScrollView whose content is a stack as wide as the scroll view (vertical scroll) or,
/// with `direction="row"`, as tall as it (horizontal scroll).
final class ScrollBox: UIScrollView {
	let column = UIStackView()
	/// Ties the content to the scroll view across the scrolling axis.
	private var extent: NSLayoutConstraint!
	/// `stick="end"`: start at the end of the content and stay there as it grows, unless the user
	/// scrolled away from the end (vertical scrolls only).
	var stickToEnd = false { didSet { if stickToEnd { setNeedsLayout() } } }
	private var lastLength: CGFloat = 0

	override func layoutSubviews() {
		super.layoutSubviews()
		let length = contentSize.height
		defer { lastLength = length }
		guard stickToEnd, length != lastLength, bounds.height > 0, !column.isHidden else { return }
		let wasAtEnd = lastLength == 0 || contentOffset.y + bounds.height - adjustedContentInset.bottom >= lastLength - 1
		if wasAtEnd {
			setContentOffset(CGPoint(x: contentOffset.x, y: max(-adjustedContentInset.top, length - bounds.height + adjustedContentInset.bottom)), animated: false)
		}
	}

	init() {
		super.init(frame: .zero)
		alwaysBounceVertical = true
		column.axis = .vertical
		column.alignment = .fill
		column.translatesAutoresizingMaskIntoConstraints = false
		addSubview(column)
		extent = column.widthAnchor.constraint(equalTo: frameLayoutGuide.widthAnchor)
		NSLayoutConstraint.activate([
			column.topAnchor.constraint(equalTo: contentLayoutGuide.topAnchor),
			column.bottomAnchor.constraint(equalTo: contentLayoutGuide.bottomAnchor),
			column.leadingAnchor.constraint(equalTo: contentLayoutGuide.leadingAnchor),
			column.trailingAnchor.constraint(equalTo: contentLayoutGuide.trailingAnchor),
			extent
		])
	}

	func setHorizontal(_ horizontal: Bool) {
		extent.isActive = false
		extent = horizontal
			? column.heightAnchor.constraint(equalTo: frameLayoutGuide.heightAnchor)
			: column.widthAnchor.constraint(equalTo: frameLayoutGuide.widthAnchor)
		extent.isActive = true
		alwaysBounceVertical = !horizontal
		alwaysBounceHorizontal = horizontal
	}

	required init?(coder: NSCoder) { fatalError("not used") }
}
#endif
