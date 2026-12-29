#if os(iOS)
import SvelteNativeCore
import UIKit

/// The iOS view layer: one UIKit view per node id (see SvelteNativeCore/NativeOps.swift).
///
/// - `root` (id 0) and `box`: UIStackView — direction, gap, padding, align, background, radius
/// - `scroll`: UIScrollView around a column stack — direction (`row`: scrolls horizontally), gap, padding,
///   align (needs grow or height)
/// - `webview`: NodeWebView (WKWebView) — src, html, baseUrl, command; fires `load`, `error`, `message`
/// - `select`: NodeSelect (a UIButton showing a UIMenu) — options (JSON array of strings), value, disabled;
///   fires `change` (`value`)
/// - `text` / `label`: UILabel (wrapping) — size, weight, color
/// - `button`: UIButton (gray configuration) — disabled; fires `click`
/// - `input`: UITextField — value, placeholder, type (`password`, `email`); fires `input` and
///   `submit` (Return)
/// - `slider`: UISlider — value, min, max, step, disabled; fires `input` (dragging) and `change` (released)
/// - `toggle`: UISwitch — checked, disabled; fires `change` (`checked`)
/// - `img`: UIImageView — src, alt, fit, radius, width, height; fires `load` and `error`
/// - `overlay`: a BoxView above the app's content, over a ScrimView — edge, x, y, scrim; fires `close` (the scrim was tapped)
/// - any: grow, width, height
///
/// With a styling engine, `class` adds the attributes of NativeStyle (packages/svelte-appkit/src/style.d.ts):
/// see Paint.swift for how they are drawn. `bezel` false on a button or input: drawn by its style
/// alone, without the system's shape.
final class UIKitTree: NativeTree {
	private(set) var views: [Int: UIView] = [:]
	private var kinds: [Int: String] = [:]
	private var ids: [ObjectIdentifier: Int] = [:]
	private var grows: Set<Int> = []
	/// The `overlay` panels (their views are in `views`; they hang on the app's content view, not in a stack), each with its
	/// scrim, edge and offsets, and the constraints that place it.
	private var overlayIds: Set<Int> = []
	private var scrims: [Int: ScrimView] = [:]
	private var overlayEdge: [Int: String] = [:]
	private var overlayOffset: [Int: (x: CGFloat, y: CGFloat)] = [:]
	private var overlayConstraints: [Int: [NSLayoutConstraint]] = [:]
	/// Each non-growing stack child's weak "fit your content" size constraint (see applyGrow).
	private var fits: [ObjectIdentifier: NSLayoutConstraint] = [:]
	private var crossAlign: [Int: String] = [:]
	private var sizeConstraints: [Int: [String: NSLayoutConstraint]] = [:]
	/// `maxwidth` of each box (a child of a column: at most this wide, centered when the column is wider), and the
	/// constraints that make a column's children fill up to it.
	private var maxWidths: [Int: Double] = [:]
	private var maxConstraints: [Int: [NSLayoutConstraint]] = [:]
	private var fonts: [Int: (size: CGFloat, weight: UIFont.Weight)] = [:]
	/// Set once the JS runtime exists (events go back through it).
	var onEvent: ((Int, String, [String: Any]) -> Void)?

	init(root: BoxView) {
		views[0] = root
		kinds[0] = "root"
		ids[ObjectIdentifier(root)] = 0
	}

	/// The stack holding a container's children: the view itself for a box, the column of a scroll.
	private func stack(for id: Int) -> BoxView? {
		views[id] as? BoxView ?? (views[id] as? ScrollBox)?.column
	}

	func create(_ id: Int, kind: String) {
		let view: UIView
		switch kind {
		case "scroll":
			let scroll = ScrollBox()
			ids[ObjectIdentifier(scroll.column)] = id // so its children find their parent's id
			view = scroll
		case "text", "label":
			view = NodeLabel()
		case "button":
			let button = NodeButton()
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
		case "webview":
			view = NodeWebView(id: id) { [weak self] id, type, payload in self?.onEvent?(id, type, payload) }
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
			let field = NodeField()
			field.returnKeyType = .done
			field.addAction(UIAction { [unowned self, unowned field] _ in
				onEvent?(id, "input", ["value": field.text ?? ""])
			}, for: .editingChanged)
			field.addAction(UIAction { [unowned self, unowned field] _ in
				onEvent?(id, "submit", ["value": field.text ?? ""])
			}, for: .primaryActionTriggered)
			view = field
		case "textarea":
			view = NodeTextArea { [unowned self] value in onEvent?(id, "input", ["value": value]) }
		case "overlay":
			let scrim = ScrimView()
			scrim.translatesAutoresizingMaskIntoConstraints = false
			scrim.onTap = { [unowned self] in onEvent?(id, "close", [:]) }
			overlayIds.insert(id)
			scrims[id] = scrim
			view = BoxView()
		default: // box, and unknown tags
			view = BoxView()
		}
		view.translatesAutoresizingMaskIntoConstraints = false
		views[id] = view
		kinds[id] = kind
		ids[ObjectIdentifier(view)] = id
	}

	func release(_ id: Int) {
		guard let view = views.removeValue(forKey: id) else { return }
		if overlayIds.remove(id) != nil {
			scrims.removeValue(forKey: id)?.removeFromSuperview()
			overlayEdge[id] = nil
			overlayOffset[id] = nil
			overlayConstraints[id] = nil
		}
		if let scroll = view as? ScrollBox { ids[ObjectIdentifier(scroll.column)] = nil }
		view.removeFromSuperview() // also removes it from a stack's arranged subviews
		ids[ObjectIdentifier(view)] = nil
		fits.removeValue(forKey: ObjectIdentifier(view))?.isActive = false
		kinds[id] = nil
		grows.remove(id)
		crossAlign[id] = nil
		maxWidths[id] = nil
		NSLayoutConstraint.deactivate(maxConstraints.removeValue(forKey: id) ?? [])
		sizeConstraints[id] = nil
		fonts[id] = nil
	}

	func setText(_ id: Int, _ text: String) {
		switch views[id] {
		case let label as UILabel: label.text = text
		case let button as NodeButton: button.label = text
		default: break
		}
	}

	func setChildren(_ id: Int, _ allChildren: [Int]) {
		guard let stack = stack(for: id) else { return }
		// An overlay child is not laid out in its parent: it hangs on the app's content, above everything.
		let children = allChildren.filter { !overlayIds.contains($0) }
		for overlay in allChildren where overlayIds.contains(overlay) { attachOverlay(overlay) }
		let wanted = children.compactMap { views[$0] }
		if stack.arrangedSubviews.filter({ !($0 is Spacer) }) != wanted {
			for view in stack.arrangedSubviews { view.removeFromSuperview() }
			for view in wanted { stack.addArrangedSubview(view) }
		}
		applyGrow(stack)
		applyMaxWidths(id, stack)
		hugAcross(id, stack)
		if id == 0 { paintScreen() }
	}

	/// Puts an overlay's scrim and panel on the app's content view, above everything, and places the panel.
	private func attachOverlay(_ id: Int) {
		guard let panel = views[id], let scrim = scrims[id], let host = views[0]?.superview else { return }
		if panel.superview !== host {
			scrim.removeFromSuperview()
			panel.removeFromSuperview()
			host.addSubview(scrim)
			host.addSubview(panel)
			NSLayoutConstraint.activate([
				scrim.topAnchor.constraint(equalTo: host.topAnchor),
				scrim.bottomAnchor.constraint(equalTo: host.bottomAnchor),
				scrim.leadingAnchor.constraint(equalTo: host.leadingAnchor),
				scrim.trailingAnchor.constraint(equalTo: host.trailingAnchor)
			])
		}
		placeOverlay(id)
	}

	private func placeOverlay(_ id: Int) {
		guard let panel = views[id], let host = panel.superview, overlayIds.contains(id) else { return }
		NSLayoutConstraint.deactivate(overlayConstraints[id] ?? [])
		let offset = overlayOffset[id] ?? (x: 0, y: 0)
		let placed = OverlayPlacement.constraints(panel: panel, host: host, edge: overlayEdge[id] ?? "center", x: offset.x, y: offset.y)
		NSLayoutConstraint.activate(placed)
		overlayConstraints[id] = placed
	}

	/// The outer box stops at the safe area: its background continues behind the bars.
	private func paintScreen() {
		let content = views[0]?.subviews.filter { !($0 is Spacer) } ?? []
		let background = content.count == 1 ? (content[0] as? PaintedView)?.paint.background : nil
		views[0]?.superview?.backgroundColor = background ?? .systemBackground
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
	private func applyGrow(_ stack: BoxView) {
		var anyGrows = false
		for view in stack.arrangedSubviews {
			guard let childId = ids[ObjectIdentifier(view)] else { continue }
			let grows = grows.contains(childId)
			anyGrows = anyGrows || grows
			// 999, not 750: UIButton's own layout outweighs 750, and it would stretch instead.
			view.setContentHuggingPriority(grows ? .init(1) : .init(999), for: stack.axis)
			if stack.axis == .horizontal, view is NodeLabel { view.setContentCompressionResistancePriority(grows ? .init(700) : .init(750), for: .horizontal) }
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
		// Growing siblings take equal shares (above their hugging, below everything else).
		NSLayoutConstraint.deactivate(stack.shares)
		let growing = stack.arrangedSubviews.filter { ids[ObjectIdentifier($0)].map(grows.contains) ?? false }
		stack.shares = growing.dropFirst().map { view in
			let share = stack.axis == .vertical ? view.heightAnchor.constraint(equalTo: growing[0].heightAnchor)
				: view.widthAnchor.constraint(equalTo: growing[0].widthAnchor)
			share.priority = .init(2)
			return share
		}
		NSLayoutConstraint.activate(stack.shares)
		// Spacers take the space the children leave: after them, or before and around (`justify`).
		let between = stack.justify == "between" && stack.arrangedSubviews.filter { !($0 is Spacer) }.count > 1
		let before = !anyGrows && (stack.justify == "end" || stack.justify == "center")
		let after = !anyGrows && !between && stack.justify != "end"
		stack.distribution = between && !anyGrows ? .equalSpacing : .fill
		defer {
			// `gap` goes between children, not between a child and a spacer.
			let views = stack.arrangedSubviews
			for (view, next) in zip(views, views.dropFirst()) {
				stack.setCustomSpacing(view is Spacer || next is Spacer ? 0 : UIStackView.spacingUseDefault, after: view)
			}
		}
		let views = stack.arrangedSubviews
		let isRight = (views.first is Spacer) == before && (views.last is Spacer) == after
			&& views.filter { $0 is Spacer }.count == (before ? 1 : 0) + (after ? 1 : 0)
		guard !isRight || views.count < 2 else { return }
		for view in views where view is Spacer { view.removeFromSuperview() }
		var first: Spacer?
		if before {
			let spacer = Spacer(along: stack.axis)
			stack.insertArrangedSubview(spacer, at: 0)
			first = spacer
		}
		if after {
			let spacer = Spacer(along: stack.axis)
			stack.addArrangedSubview(spacer)
			if let first {
				(stack.axis == .vertical ? first.heightAnchor.constraint(equalTo: spacer.heightAnchor)
					: first.widthAnchor.constraint(equalTo: spacer.widthAnchor)).isActive = true
			}
		}
	}

	func setAttribute(_ id: Int, _ name: String, _ value: AttributeValue) {
		guard let view = views[id] else { return }
		if overlayIds.contains(id) {
			switch name {
			case "edge":
				overlayEdge[id] = value.string
				placeOverlay(id)
				return
			case "x", "y":
				var offset = overlayOffset[id] ?? (x: 0, y: 0)
				if name == "x" { offset.x = CGFloat(value.number ?? 0) } else { offset.y = CGFloat(value.number ?? 0) }
				overlayOffset[id] = offset
				placeOverlay(id)
				return
			case "scrim":
				scrims[id]?.color = value.string == "none" ? nil : value.string.flatMap(Self.color) ?? UIColor.black.withAlphaComponent(0.4)
				return
			default: break
			}
		}
		switch name {
		case "grow":
			if value.isOn { grows.insert(id) } else { grows.remove(id) }
			if let parent = view.superview as? BoxView { applyGrow(parent) }
			return
		case "width", "height":
			setSize(id, view, name, value.number)
			return
		case "maxwidth":
			maxWidths[id] = value.number
			if let parent = view.superview as? UIStackView, let parentId = ids[ObjectIdentifier(parent)] { applyAlignment(parentId, parent) }
			return
		case "background", "radius", "borderWidth", "borderColor", "hoverBackground":
			guard let painted = view as? PaintedView else { break }
			switch name {
			case "background": painted.paint.background = value.string.flatMap(Self.color)
			case "radius": painted.paint.radius = value.number ?? 0
			case "borderWidth": painted.paint.borderWidth = value.number ?? 0
			case "borderColor": painted.paint.borderColor = value.string.flatMap(Self.color)
			default: painted.paint.hoverBackground = value.string.flatMap(Self.color)
			}
			painted.repaint()
			if name == "background", view.superview === views[0] { paintScreen() }
			return
		case "opacity":
			if let button = view as? NodeButton { button.opacity = value.number ?? 1 } else { view.alpha = value.number ?? 1 }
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
				let p = Self.insets(value)
				stack.isLayoutMarginsRelativeArrangement = true
				stack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: p.top, leading: p.left, bottom: p.bottom, trailing: p.right)
			case "justify":
				stack.justify = value.string
				applyGrow(stack)
			case "clickable":
				if value.isOn, stack.tap == nil {
					let tap = TapGesture { [unowned self] in onEvent?(id, "click", [:]) }
					stack.addGestureRecognizer(tap)
					stack.tap = tap
				} else if !value.isOn, let tap = stack.tap {
					stack.removeGestureRecognizer(tap)
					stack.tap = nil
				}
			case "sortable":
				if value.isOn, stack.sortable == nil {
					let sortable = Sortable(stack: stack)
					sortable.onReorder = { [unowned self] from, to in onEvent?(id, "reorder", ["from": from, "to": to]) }
					stack.sortable = sortable
				} else if !value.isOn, let sortable = stack.sortable {
					sortable.detach()
					stack.sortable = nil
				}
			case "align":
				crossAlign[id] = value.string
				applyAlignment(id, stack)
			default: break
			}
			return
		}

		switch view {
		case let web as NodeWebView:
			web.setAttribute(name, value)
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
			case "tint": box.tint = value.string.flatMap(Self.color)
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
		case let button as NodeButton:
			switch name {
			case "disabled": button.isEnabled = !value.isOn
			case "bezel": button.styled = value.raw != nil && !value.isOn
			case "padding": button.padding = Self.insets(value)
			case "size": button.textSize = value.number
			case "weight": button.textWeight = value.string.map(Self.weight)
			case "color": button.textColor = value.string.flatMap(Self.color)
			default: break
			}
		case let area as NodeTextArea:
			switch name {
			case "value": area.setFromJS(value.string ?? "")
			case "placeholder": area.placeholderLabel.text = value.string
			case "rows": area.rows = max(1, Int(value.number ?? 3))
			case "bezel": area.backgroundColor = value.raw != nil && !value.isOn ? .clear : .secondarySystemBackground // styled: on its box's background
			case "disabled": area.isEditable = !value.isOn
			case "size", "weight": area.font = font(id, name, value)
			case "color": area.textColor = value.string.flatMap(Self.color) ?? .label
			default: break
			}
		case let field as NodeField:
			switch name {
			case "value":
				let text = value.string ?? ""
				if field.text != text { field.text = text } // don't move the caret needlessly
			case "placeholder": field.placeholderText = value.string
			case "type":
				let type = value.string ?? "text"
				field.isSecureTextEntry = type == "password"
				field.keyboardType = type == "email" ? .emailAddress : .default
				field.textContentType = type == "password" ? .password : type == "email" ? .emailAddress : nil
				let plain = type == "password" || type == "email"
				field.autocapitalizationType = plain ? .none : .sentences
				field.autocorrectionType = plain ? .no : .default
				field.spellCheckingType = plain ? .no : .default
			case "bezel": field.styled = value.raw != nil && !value.isOn
			case "padding": field.padding = Self.insets(value)
			case "placeholderColor": field.placeholderColor = value.string.flatMap(Self.color)
			case "color": field.textColor = value.string.flatMap(Self.color) ?? .label
			case "textAlign": field.textAlignment = Self.textAlignment(value.string)
			case "size", "weight": field.font = font(id, name, value)
			default: break
			}
		case let label as NodeLabel:
			switch name {
			case "size", "weight": label.font = font(id, name, value)
			case "color": label.textColor = value.string.flatMap(Self.color) ?? .label
			case "padding": label.padding = Self.insets(value)
			case "lines":
				label.numberOfLines = max(0, Int(value.number ?? 0))
				label.invalidateIntrinsicContentSize()
			case "textAlign": label.textAlignment = Self.textAlignment(value.string)
			default: break
			}
		default: break
		}
	}

	/// The font of a label or input after its `size` or `weight` changed.
	private func font(_ id: Int, _ name: String, _ value: AttributeValue) -> UIFont {
		var font = fonts[id] ?? (17, .regular)
		if name == "size" { font.size = value.number ?? 17 } else { font.weight = Self.weight(value.string) }
		fonts[id] = font
		return .systemFont(ofSize: font.size, weight: font.weight)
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
		applyMaxWidths(id, stack)
		hugAcross(id, stack)
	}

	/// What fills its box across doesn't hold the box to its own size: the labels of a growing column pulled it
	/// back to their width, and a sibling took the free space.
	private func hugAcross(_ id: Int, _ stack: UIStackView) {
		let fills = crossAlign[id] == "fill" || (crossAlign[id] == nil && stack.axis == .vertical)
		let across: NSLayoutConstraint.Axis = stack.axis == .horizontal ? .vertical : .horizontal
		for child in stack.arrangedSubviews where !(child is Spacer) {
			child.setContentHuggingPriority(fills ? .init(1) : .init(251), for: across)
			// Text that fills a box wraps before the buttons next to that box are cut.
			if stack.axis == .vertical, child is NodeLabel { child.setContentCompressionResistancePriority(fills ? .init(700) : .init(750), for: .horizontal) }
		}
	}

	/// A column with a `maxWidth` child centers its children, each filling the column up to its own maximum
	/// (UIStackView's `.fill` would force every child to the full width).
	private func applyMaxWidths(_ id: Int, _ stack: UIStackView) {
		NSLayoutConstraint.deactivate(maxConstraints.removeValue(forKey: id) ?? [])
		let fills = stack.axis == .vertical && (crossAlign[id] == nil || crossAlign[id] == "fill")
		if fills { stack.alignment = .fill } // the child with a maximum may be gone
		guard fills, stack.arrangedSubviews.contains(where: { view in ids[ObjectIdentifier(view)].flatMap { maxWidths[$0] } != nil }) else { return }
		stack.alignment = .center
		var made: [NSLayoutConstraint] = []
		for child in stack.arrangedSubviews {
			let fill = child.widthAnchor.constraint(equalTo: stack.layoutMarginsGuide.widthAnchor)
			fill.priority = .init(999)
			made.append(fill)
			if let childId = ids[ObjectIdentifier(child)], let max = maxWidths[childId] {
				made.append(child.widthAnchor.constraint(lessThanOrEqualToConstant: max))
			}
		}
		NSLayoutConstraint.activate(made)
		maxConstraints[id] = made
	}

	/// Loads `src` into the image view, then fires `load` (with the natural size, in pixels) or `error`.
	/// A load that finishes after `src` changed again (or after the view was released) is dropped.
	private func loadImage(_ id: Int, _ box: ImageBox, _ src: String?) {
		box.src = src
		box.loaded = nil
		guard let src, !src.isEmpty else {
			box.state = "empty"
			return
		}
		box.state = "loading"
		ImageLoader.shared.load(src) { [weak self, weak box] data in
			guard let self, let box, box.src == src, views[id] === box else { return }
			if let data, let image = UIImage(data: data), let cg = image.cgImage {
				box.loaded = image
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

	/// `padding`: one number, or "top right bottom left".
	static func insets(_ value: AttributeValue) -> UIEdgeInsets {
		if let p = value.number { return UIEdgeInsets(top: p, left: p, bottom: p, right: p) }
		let sides = (value.string ?? "").split(separator: " ").compactMap { Double($0) }
		guard sides.count == 4 else { return .zero }
		return UIEdgeInsets(top: sides[0], left: sides[3], bottom: sides[2], right: sides[1])
	}

	static func textAlignment(_ value: String?) -> NSTextAlignment {
		switch value {
		case "center": return .center
		case "end": return .right
		default: return .natural
		}
	}

	/// A color attribute. `light-dark(…)` becomes a dynamic color: it follows the system's theme.
	static func color(_ value: String) -> UIColor? {
		let (light, dark) = splitLightDark(value)
		guard light != dark else { return plainColor(light) }
		guard let light = plainColor(light), let dark = plainColor(dark) else { return nil }
		return UIColor { $0.userInterfaceStyle == .dark ? dark : light }
	}

	private static func plainColor(_ value: String) -> UIColor? {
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

	/// The app's views, then each open `overlay` (they hang on the app's content, not under the root).
	func describe() -> String {
		describe(views[0]!, depth: 0) + overlayIds.sorted().compactMap { views[$0] }.map { describe($0, depth: 0) }.joined()
	}

	private func describe(_ view: UIView, depth: Int) -> String {
		let kind = ids[ObjectIdentifier(view)].flatMap { kinds[$0] } ?? "?"
		let f = view.frame
		var line = String(repeating: "  ", count: depth) + "<\(kind)> [\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))×\(Int(f.height))]"
		switch view {
		case let slider as UISlider: line += " value \(formatSliderValue(Double(slider.value)))"
		case let toggle as UISwitch: line += toggle.isOn ? " checked" : " unchecked"
		case let box as ImageBox: line += " \(box.state)"
		case let select as NodeSelect: line += " \"\(select.selectedOption ?? "")\""
		case let area as NodeTextArea: line += " \"\(area.text ?? "")\""
		case let button as NodeButton: line += " \"\(button.label)\""
		case let field as UITextField where field.isSecureTextEntry:
			line += " \"\(String(repeating: "•", count: field.text?.count ?? 0))\" password"
		case let field as UITextField: line += " \"\(field.text ?? "")\""
		case let label as UILabel: line += " \"\(label.text ?? "")\""
		default: break
		}
		if let view = view as? PaintedView { line += view.paint.description(in: view.traitCollection, pressed: view.isPressed) }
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
private final class Spacer: UIView {
	init(along axis: NSLayoutConstraint.Axis) {
		super.init(frame: .zero)
		setContentHuggingPriority(.init(1), for: axis)
		setContentCompressionResistancePriority(.init(1), for: axis)
	}

	required init?(coder: NSCoder) { fatalError("not used") }
}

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
final class ImageBox: UIImageView, PaintedView {
	let paint = Paint()
	var src: String?
	/// For describe(): empty, loading, loaded W×H, failed.
	var state = "empty"
	/// What was loaded: shown as a template (drawn in `tint`) when there is a tint.
	var loaded: UIImage? { didSet { showLoaded() } }
	/// `tint`: the image's opaque pixels are drawn in this color (an icon: white on transparent).
	var tint: UIColor? {
		didSet {
			tintColor = tint
			showLoaded()
		}
	}

	private func showLoaded() {
		image = tint == nil ? loaded : loaded?.withRenderingMode(.alwaysTemplate)
	}

	init() {
		super.init(frame: .zero)
		contentMode = .scaleAspectFit
		clipsToBounds = true
		repaintOnThemeChange()
	}

	required init?(coder: NSCoder) { fatalError("not used") }

	override func layoutSubviews() {
		super.layoutSubviews()
		repaint()
	}
}

/// `select`: a button that shows the selected option and opens a menu of the options (the menu
/// updates the title itself, `changesSelectionAsPrimaryAction`).
final class NodeSelect: UIButton {
	var options: [String] = []
	var wanted: String?
	var onChange: ((String) -> Void)?
	private(set) var selectedOption: String?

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
		selectedOption = current
		// An empty menu throws with changesSelectionAsPrimaryAction (options that are still loading).
		menu = options.isEmpty ? nil : UIMenu(children: options.map { title in
			UIAction(title: title, state: title == current ? .on : .off) { [weak self] _ in self?.choose(title) }
		})
	}

	/// What picking an option in the menu does.
	func choose(_ title: String) {
		wanted = title
		selectedOption = title
		onChange?(title)
	}
}

/// `scroll`: a UIScrollView whose content is a stack as wide as the scroll view (vertical scroll) or,
/// with `direction="row"`, as tall as it (horizontal scroll).
final class ScrollBox: UIScrollView, PaintedView {
	let paint = Paint()
	let column = BoxView()
	/// Ties the content to the scroll view across the scrolling axis.
	private var extent: NSLayoutConstraint!
	/// `stick="end"`: start at the end of the content and stay there as it grows, unless the user
	/// scrolled away from the end (vertical scrolls only).
	var stickToEnd = false { didSet { if stickToEnd { setNeedsLayout() } } }
	private var lastLength: CGFloat = 0
	private var lastHeight: CGFloat = 0

	override func layoutSubviews() {
		super.layoutSubviews()
		let length = contentSize.height, height = bounds.height
		let shrank = height < lastHeight, resized = height != lastHeight
		let wasAtEnd = lastLength == 0 || contentOffset.y + lastHeight - adjustedContentInset.bottom >= lastLength - 1
		defer { (lastLength, lastHeight) = (length, height) }
		guard height > 0, !column.isHidden else { return }
		// The keyboard took part of the room: what is being typed in stays in sight
		if shrank, let field = firstResponder(in: column) {
			scrollRectToVisible(field.convert(field.bounds, to: self).insetBy(dx: 0, dy: -12), animated: false)
		} else if stickToEnd, resized || length != lastLength, wasAtEnd {
			setContentOffset(CGPoint(x: contentOffset.x, y: max(-adjustedContentInset.top, length - height + adjustedContentInset.bottom)), animated: false)
		}
	}

	private func firstResponder(in view: UIView) -> UIView? {
		if view.isFirstResponder { return view }
		for child in view.subviews { if let found = firstResponder(in: child) { return found } }
		return nil
	}

	init() {
		super.init(frame: .zero)
		alwaysBounceVertical = true
		keyboardDismissMode = .interactive // dragging down over the keyboard puts it away
		repaintOnThemeChange()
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

/// `textarea`: several lines of editable text (UITextView). `rows` is the height in lines (it scrolls
/// past that); Return adds a line. `input` fires on each edit by the user.
final class NodeTextArea: UITextView, UITextViewDelegate {
	let placeholderLabel = UILabel()
	var rows = 3 { didSet { invalidateIntrinsicContentSize() } }
	private let onInput: (String) -> Void
	private var fromJS = false

	init(onInput: @escaping (String) -> Void) {
		self.onInput = onInput
		super.init(frame: .zero, textContainer: nil)
		delegate = self
		font = .preferredFont(forTextStyle: .body)
		backgroundColor = .secondarySystemBackground
		layer.cornerRadius = 8
		textContainerInset = UIEdgeInsets(top: 8, left: 6, bottom: 8, right: 6)
		placeholderLabel.textColor = .placeholderText
		placeholderLabel.font = font
		placeholderLabel.numberOfLines = 0
		placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
		addSubview(placeholderLabel)
		NSLayoutConstraint.activate([
			placeholderLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 11),
			placeholderLabel.topAnchor.constraint(equalTo: topAnchor, constant: 8),
		])
	}

	required init?(coder: NSCoder) { fatalError("not used") }

	override var intrinsicContentSize: CGSize {
		let line = (font ?? .preferredFont(forTextStyle: .body)).lineHeight
		return CGSize(width: UIView.noIntrinsicMetric, height: ceil(line) * CGFloat(rows) + textContainerInset.top + textContainerInset.bottom)
	}

	func setFromJS(_ value: String) {
		guard text != value else { return }
		fromJS = true
		text = value
		fromJS = false
		placeholderLabel.isHidden = !value.isEmpty
	}

	func textViewDidChange(_ textView: UITextView) {
		placeholderLabel.isHidden = !textView.text.isEmpty
		if !fromJS { onInput(textView.text) }
	}
}
#endif
