#if os(macOS)
import AppKit
import SvelteNativeCore

/// The macOS view layer: one AppKit view per node id (see SvelteNativeCore/NativeOps.swift).
///
/// Elements:
/// - `root`: the window's content (id 0), a vertical stack
/// - `box`: NSStackView — direction, gap, padding, align, grow, width, height, background, radius
/// - `scroll`: NSScrollView around a column stack — direction (`row`: scrolls horizontally), gap, padding,
///   align (needs grow or height)
/// - `text`: label — size, weight, color, grow
/// - `button`: NSButton — disabled, grow; fires `click`
/// - `input`: NSTextField — value, placeholder, type (`password`: a secure cell), grow, width; fires
///   `input` and `submit`
/// - `slider`: NSSlider — value, min, max, step, disabled; fires `input` (dragging) and `change` (released)
/// - `toggle`: NSSwitch — checked, disabled; fires `change` (`checked`)
/// - `img`: ImageBox (layer-backed) — src, alt, fit, radius, width, height; fires `load` and `error`
/// - `webview`: NodeWebView (WKWebView) — src, html, baseUrl, command; fires `load`, `error`, `message`
/// - `select`: NodeSelect (NSPopUpButton) — options (JSON array of strings), value, disabled; fires `change` (`value`)
/// - `overlay`: a BoxView above the window's content, over a ScrimView — edge, x, y, scrim; fires `close` (the scrim was clicked)
/// - `label`: bare text inside a box
///
/// With a styling engine, `class` adds the attributes of NativeStyle (packages/svelte-appkit/src/style.d.ts):
/// see Paint.swift for how they are drawn. `bezel` false on a button or input: drawn by its style
/// alone, without the system's bezel.
final class AppKitTree: NSObject, NativeTree, NSTextFieldDelegate {
	private(set) var views: [Int: NSView] = [:]
	private var kinds: [Int: String] = [:]
	private var grows: Set<Int> = []
	private var sizeConstraints: [Int: [String: NSLayoutConstraint]] = [:]
	/// `maxwidth` of each box, and its "at most this wide" constraint (a child of a column: centered when the column is wider).
	private var maxWidths: [Int: Double] = [:]
	private var maxConstraints: [Int: NSLayoutConstraint] = [:]
	/// `align` of each box (nil: fill for columns, center for rows).
	private var crossAlign: [Int: String] = [:]
	/// `justify` of each box: where its children go when none of them grows.
	private var mainAlign: [Int: String] = [:]
	/// The constraint making a child fill its stack's cross axis, by child id.
	private var fillConstraints: [Int: NSLayoutConstraint] = [:]
	/// The constraints keeping a child that doesn't fill inside its stack's padding, across its axis, by child id.
	private var insideConstraints: [Int: [NSLayoutConstraint]] = [:]
	/// By stack: the equal shares of its growing children (see shareGrowth).
	private var growthConstraints: [Int: [NSLayoutConstraint]] = [:]
	/// How hard an element holds on to its natural size on each axis (see hugChildren).
	private struct Hug: Equatable { var horizontal: Float = 250, vertical: Float = 250 }
	private var hugs: [Int: Hug] = [:]
	/// A scroll's constraint tying its document to the clip view across the scrolling axis (the width
	/// of a vertical scroll, the height of a horizontal one).
	private var scrollExtents: [Int: NSLayoutConstraint] = [:]
	private var ids: [ObjectIdentifier: Int] = [:]
	/// The `overlay` panels (their views are in `views`; they hang on the window's content view, not in a stack), each with its
	/// scrim, edge and offsets, and the constraints that place it.
	private var overlayIds: Set<Int> = []
	private var scrims: [Int: ScrimView] = [:]
	private var overlayEdge: [Int: String] = [:]
	private var overlayOffset: [Int: (x: CGFloat, y: CGFloat)] = [:]
	private var overlayConstraints: [Int: [NSLayoutConstraint]] = [:]
	/// Set by main.swift once the JS runtime exists (events go back through it).
	var onEvent: ((Int, String, [String: Any]) -> Void)?

	init(root: NSStackView) {
		super.init()
		views[0] = root
		kinds[0] = "root"
		ids[ObjectIdentifier(root)] = 0
	}

	// MARK: - Operations

	/// The stack holding a container's children: the view itself for a box, the document of a scroll.
	private func stack(for id: Int) -> NSStackView? {
		views[id] as? NSStackView ?? (views[id] as? NSScrollView)?.documentView as? NSStackView
	}

	func create(_ id: Int, kind: String) {
		let view: NSView
		switch kind {
		case "scroll":
			let scroll = NodeScroll()
			scroll.drawsBackground = false
			scroll.hasVerticalScroller = true
			scroll.autohidesScrollers = true
			let column = BoxView()
			column.orientation = .vertical
			column.spacing = 0
			column.translatesAutoresizingMaskIntoConstraints = false
			scroll.documentView = column
			let clip = scroll.contentView
			let extent = column.widthAnchor.constraint(equalTo: clip.widthAnchor)
			scrollExtents[id] = extent
			NSLayoutConstraint.activate([
				column.topAnchor.constraint(equalTo: clip.topAnchor),
				column.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
				extent
			])
			ids[ObjectIdentifier(column)] = id // so its children find their parent's id
			scroll.track(column)
			view = scroll
		case "box":
			let stack = BoxView()
			stack.orientation = .vertical
			stack.spacing = 0
			view = stack
		case "overlay":
			let panel = BoxView()
			panel.orientation = .vertical
			panel.spacing = 0
			let scrim = ScrimView()
			scrim.translatesAutoresizingMaskIntoConstraints = false
			scrim.onClick = { [unowned self] in onEvent?(id, "close", [:]) }
			overlayIds.insert(id)
			scrims[id] = scrim
			view = panel
		case "text", "label":
			let label = NodeLabel(wrappingLabelWithString: "")
			label.isSelectable = false
			// A wrapping label gives way at 250, below the stacks' hugging: a box hugging its text squeezed it to
			// nothing. Still below the window's own size (500): a long text wraps rather than widening the window.
			label.setContentCompressionResistancePriority(.init(480), for: .horizontal)
			view = label
		case "button":
			let button = NodeButton(title: "", target: self, action: #selector(buttonClicked(_:)))
			button.nodeId = id
			button.bezelStyle = .push
			view = button
		case "img":
			view = ImageBox()
		case "slider":
			let slider = NodeSlider()
			slider.nodeId = id
			slider.minValue = 0
			slider.maxValue = 100
			slider.isContinuous = true
			slider.target = self
			slider.action = #selector(sliderMoved(_:))
			slider.onRelease = { [unowned self, unowned slider] in
				onEvent?(id, "change", ["value": slider.doubleValue])
			}
			view = slider
		case "webview":
			view = NodeWebView(id: id) { [weak self] id, type, payload in self?.onEvent?(id, type, payload) }
		case "select":
			let select = NodeSelect()
			select.nodeId = id
			select.target = self
			select.action = #selector(selectChanged(_:))
			view = select
		case "textarea":
			let area = NodeTextArea { [unowned self] value in onEvent?(id, "input", ["value": value]) }
			area.onSubmit = { [unowned self] value in onEvent?(id, "submit", ["value": value]) }
			view = area
		case "toggle":
			let toggle = NodeSwitch()
			toggle.nodeId = id
			toggle.target = self
			toggle.action = #selector(toggleChanged(_:))
			view = toggle
		case "input":
			let field = NodeTextField()
			field.nodeId = id
			field.delegate = self
			field.target = self
			field.action = #selector(inputSubmitted(_:))
			view = field
		default:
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
		if let column = (view as? NSScrollView)?.documentView { ids[ObjectIdentifier(column)] = nil }
		if let stack = view.superview as? NSStackView { stack.removeArrangedSubview(view) }
		view.removeFromSuperview()
		ids[ObjectIdentifier(view)] = nil
		kinds[id] = nil
		crossAlign[id] = nil
		mainAlign[id] = nil
		fillConstraints[id] = nil
		insideConstraints[id] = nil
		growthConstraints[id] = nil
		hugs[id] = nil
		maxWidths[id] = nil
		maxConstraints.removeValue(forKey: id)?.isActive = false
		scrollExtents[id] = nil
		grows.remove(id)
		sizeConstraints[id] = nil
	}

	func setText(_ id: Int, _ text: String) {
		switch views[id] {
		case let button as NodeButton: button.label = text
		case let field as NSTextField: field.stringValue = text
		default: break
		}
	}

	func setChildren(_ id: Int, _ allIds: [Int]) {
		guard let stack = stack(for: id) else { return }
		// An overlay child is not laid out in its parent: it hangs on the window's content, above everything.
		let ids = allIds.filter { !overlayIds.contains($0) }
		for overlay in allIds where overlayIds.contains(overlay) { attachOverlay(overlay) }
		let wanted = ids.compactMap { views[$0] }
		if stack.arrangedSubviews != wanted {
			for view in stack.arrangedSubviews {
				stack.removeArrangedSubview(view)
				view.removeFromSuperview()
			}
			for view in wanted { stack.addArrangedSubview(view) }
		}
		let anyGrows = ids.contains { grows.contains($0) }
		let justify = mainAlign[id]
		stack.distribution = anyGrows ? .fill : justify == "between" ? .equalSpacing : .gravityAreas
		if !anyGrows, justify != "between" {
			let gravity: NSStackView.Gravity = justify == "center" ? .center : justify == "end" ? .trailing : .leading
			if stack.views(in: gravity) != wanted {
				// Out of the other areas first: a view in two of them is laid out next to itself, squeezed to nothing.
				for other in [NSStackView.Gravity.leading, .center, .trailing] where other != gravity { stack.setViews([], in: other) }
				stack.setViews(wanted, in: gravity)
			}
		}
		shareGrowth(id)
		layoutCrossAxis(id)
	}

	/// Growing siblings take equal shares; without this AppKit gives all the free space to one of them. Above
	/// their hugging (1), below everything else: a sibling that needs more for its content still gets it.
	private func shareGrowth(_ id: Int) {
		NSLayoutConstraint.deactivate(growthConstraints.removeValue(forKey: id) ?? [])
		guard let stack = stack(for: id) else { return }
		let growing = stack.arrangedSubviews.filter { idOf($0).map(grows.contains) ?? false }
		guard growing.count > 1, let first = growing.first else { return }
		let shares = growing.dropFirst().map { view in
			stack.orientation == .horizontal ? view.widthAnchor.constraint(equalTo: first.widthAnchor) : view.heightAnchor.constraint(equalTo: first.heightAnchor)
		}
		for share in shares { share.priority = .init(2) }
		NSLayoutConstraint.activate(shares)
		growthConstraints[id] = shares
	}

	/// How hard each child holds on to its natural size, along the stack and across it.
	///
	/// A box only hugs its content: when that content gives way first, both are stretched. So a child holds
	/// harder than its box (on a tie it may stretch), and what fills a box that grows gives way like that box does.
	private func hugChildren(_ id: Int) {
		guard let stack = stack(for: id) else { return }
		let horizontal = stack.orientation == .horizontal
		let own = stack === views[id] ? hugs[id] ?? Hug() : Hug() // a scroll's column doesn't follow the scroll
		let children = stack.arrangedSubviews.compactMap { view in idOf(view).map { ($0, view) } }
		let anyGrows = children.contains { grows.contains($0.0) }
		let fill = crossAlign[id] == "fill" || (crossAlign[id] == nil && !horizontal)
		for (childId, view) in children {
			let nested = view as? NSStackView
			// `grow`: the lowest, so it takes the free space. Its siblings hold harder than the default (250),
			// which what a growing child holds can pull at too (a scroll's labels).
			let along: Float = grows.contains(childId) ? 1 : max(anyGrows ? 300 : nested != nil ? 260 : 250, (horizontal ? own.horizontal : own.vertical) + 1)
			// Not filling: a leaf above a stack (on a tie the child was stretched, its text at the top).
			let ownAcross = horizontal ? own.vertical : own.horizontal
			let across = fill ? ownAcross : max(400, ownAcross + 1) + (nested != nil ? 0 : 10)
			let hug = horizontal ? Hug(horizontal: along, vertical: across) : Hug(horizontal: across, vertical: along)
			view.setContentHuggingPriority(.init(hug.horizontal), for: .horizontal)
			view.setContentHuggingPriority(.init(hug.vertical), for: .vertical)
			// A nested stack hugs its content by its own priority, not by content hugging.
			nested?.setHuggingPriority(.init(hug.horizontal), for: .horizontal)
			nested?.setHuggingPriority(.init(hug.vertical), for: .vertical)
			guard hugs[childId] != hug else { continue }
			hugs[childId] = hug
			if nested != nil { hugChildren(childId) }
		}
	}

	/// Puts an overlay's scrim and panel on the window's content view, above the app, and places the panel.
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

	/// NSStackView has no "fill" alignment: children that fill the cross axis (the default in a
	/// column, `align="fill"` in a row) get a constraint to the stack's size, minus its padding.
	private func layoutCrossAxis(_ id: Int) {
		guard let stack = stack(for: id) else { return }
		let horizontal = stack.orientation == .horizontal
		let align = crossAlign[id]
		let fill = align == "fill" || (align == nil && !horizontal)
		// A child with a maxWidth stops filling at that width, so the column centers its children (the others still fill).
		let capped = fill && !horizontal && stack.arrangedSubviews.contains { idOf($0).flatMap { maxWidths[$0] } != nil }
		stack.alignment = capped ? .centerX : fill ? (horizontal ? .top : .leading) : Self.alignment(align, horizontal: horizontal)
		let insets = stack.edgeInsets
		for child in stack.arrangedSubviews {
			guard let childId = idOf(child) else { continue }
			fillConstraints.removeValue(forKey: childId)?.isActive = false
			maxConstraints.removeValue(forKey: childId)?.isActive = false
			if !horizontal, let max = maxWidths[childId] {
				let limit = child.widthAnchor.constraint(lessThanOrEqualToConstant: max)
				limit.isActive = true
				maxConstraints[childId] = limit
			}
			NSLayoutConstraint.deactivate(insideConstraints.removeValue(forKey: childId) ?? [])
			guard fill else {
				// NSStackView pulls its edges to its children by its hugging alone: the padding was lost and small
				// children were stretched. A child keeps its own size (hugChildren), and the padding stays around it.
				let inside = horizontal
					? [child.topAnchor.constraint(greaterThanOrEqualTo: stack.topAnchor, constant: insets.top),
					   child.bottomAnchor.constraint(lessThanOrEqualTo: stack.bottomAnchor, constant: -insets.bottom)]
					: [child.leadingAnchor.constraint(greaterThanOrEqualTo: stack.leadingAnchor, constant: insets.left),
					   child.trailingAnchor.constraint(lessThanOrEqualTo: stack.trailingAnchor, constant: -insets.right)]
				for constraint in inside { constraint.priority = .init(490) }
				NSLayoutConstraint.activate(inside)
				insideConstraints[childId] = inside
				continue
			}
			let constraint = horizontal
				? child.heightAnchor.constraint(equalTo: stack.heightAnchor, constant: -(insets.top + insets.bottom))
				: child.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -(insets.left + insets.right))
			// A capped child can't fill a wider column: below the window's own size (500), or AppKit shrinks the window to the cap.
			constraint.priority = !horizontal && maxWidths[childId] != nil ? .init(490) : .init(999)
			constraint.isActive = true
			fillConstraints[childId] = constraint
		}
		hugChildren(id)
	}

	func setAttribute(_ id: Int, _ name: String, _ value: AttributeValue) {
		guard let view = views[id] else { return }
		let number = value.number
		let string = value.string

		if overlayIds.contains(id) {
			switch name {
			case "edge":
				overlayEdge[id] = string
				placeOverlay(id)
				return
			case "x", "y":
				var offset = overlayOffset[id] ?? (x: 0, y: 0)
				if name == "x" { offset.x = CGFloat(number ?? 0) } else { offset.y = CGFloat(number ?? 0) }
				overlayOffset[id] = offset
				placeOverlay(id)
				return
			case "scrim":
				scrims[id]?.color = string == "none" ? nil : string.flatMap(Self.color) ?? NSColor.black.withAlphaComponent(0.4)
				return
			default: break
			}
		}

		switch name {
		case "grow":
			if value.isOn { grows.insert(id) } else { grows.remove(id) }
			if let parent = view.superview as? NSStackView, let parentId = idOf(parent) {
				setChildren(parentId, parent.arrangedSubviews.compactMap(idOf))
			}
			return
		case "width", "height":
			setSize(id, view, name, number)
			return
		case "maxwidth":
			maxWidths[id] = number
			if let parent = view.superview as? NSStackView, let parentId = idOf(parent) { layoutCrossAxis(parentId) }
			return
		case "background", "radius", "borderWidth", "borderColor", "hoverBackground":
			guard let painted = view as? PaintedView else { break }
			switch name {
			case "background": painted.paint.background = string.flatMap(Self.color)
			case "radius": painted.paint.radius = number ?? 0
			case "borderWidth": painted.paint.borderWidth = number ?? 0
			case "borderColor": painted.paint.borderColor = string.flatMap(Self.color)
			default: painted.paint.hoverBackground = string.flatMap(Self.color)
			}
			painted.repaint()
			return
		case "opacity":
			view.alphaValue = number ?? 1
			return
		default: break
		}

		if let stack = stack(for: id) {
			switch name {
			case "direction":
				stack.orientation = string == "row" ? .horizontal : .vertical
				if let scroll = view as? NSScrollView { setScrollAxis(id, scroll, horizontal: string == "row") }
				layoutCrossAxis(id)
			case "gap": stack.spacing = number ?? 0
			case "stick": (view as? NodeScroll)?.stickToEnd = string == "end"
			case "padding":
				stack.edgeInsets = Self.insets(value)
				layoutCrossAxis(id)
			case "justify":
				mainAlign[id] = string
				setChildren(id, stack.arrangedSubviews.compactMap(idOf))
			case "clickable":
				(view as? BoxView)?.onClick = value.isOn ? { [unowned self] in onEvent?(id, "click", [:]) } : nil
			case "sortable":
				guard let box = view as? BoxView else { break }
				if value.isOn, box.sortable == nil {
					let sortable = Sortable(stack: box)
					sortable.onReorder = { [unowned self] from, to in onEvent?(id, "reorder", ["from": from, "to": to]) }
					box.sortable = sortable
				} else if !value.isOn, let sortable = box.sortable {
					sortable.detach()
					box.sortable = nil
				}
			case "align":
				crossAlign[id] = string
				layoutCrossAxis(id)
			default: break
			}
			return
		}

		switch view {
		case let web as NodeWebView:
			web.setAttribute(name, value)
		case let slider as NodeSlider:
			switch name {
			case "value": slider.wanted = number ?? 0
			case "min": slider.minValue = number ?? 0
			case "max": slider.maxValue = number ?? 100
			case "step": slider.step = number ?? 0
			case "disabled": slider.isEnabled = !value.isOn
			default: break
			}
			slider.doubleValue = slider.wanted // re-clamped to the (possibly new) range
		case let toggle as NSSwitch:
			switch name {
			case "checked": toggle.state = value.isOn ? .on : .off
			case "disabled": toggle.isEnabled = !value.isOn
			default: break
			}
		case let select as NodeSelect:
			switch name {
			case "options": select.options = Self.stringArray(string)
			case "value": select.wanted = string
			case "disabled": select.isEnabled = !value.isOn
			default: break
			}
			select.sync()
		case let area as NodeTextArea:
			switch name {
			case "value": area.setFromJS(string ?? "")
			case "placeholder": area.placeholder.stringValue = string ?? ""
			case "bezel": area.styled = value.raw != nil && !value.isOn
			case "enterkeyhint": area.returnSends = string == "send"
			case "rows": area.rows = max(1, Int(number ?? 3))
			case "disabled": area.textView.isEditable = !value.isOn
			case "size": area.textView.font = .systemFont(ofSize: CGFloat(number ?? 13))
			case "color": area.textView.textColor = string.flatMap(Self.color) ?? .textColor
			default: break
			}
		case let box as ImageBox:
			switch name {
			case "src": loadImage(id, box, value.string)
			case "tint": box.tint = string.flatMap(Self.color)
			case "fit": box.fit = string ?? "contain"
			case "alt":
				box.setAccessibilityElement(string != nil)
				box.setAccessibilityRole(.image)
				box.setAccessibilityLabel(string)
			default: break
			}
		case let button as NodeButton:
			switch name {
			case "disabled": button.isEnabled = !value.isOn
			case "bezel": button.styled = value.raw != nil && !value.isOn
			case "padding": button.padding = Self.insets(value)
			case "size": button.textSize = number
			case "weight": button.textWeight = string.map(Self.weight)
			case "color": button.textColor = string.flatMap(Self.color)
			default: break
			}
		case let field as NSTextField where field.isEditable:
			switch name {
			case "value":
				let text = string ?? ""
				if field.stringValue != text { field.stringValue = text } // don't move the caret needlessly
			case "placeholder", "placeholderColor":
				guard let field = field as? NodeTextField else { break }
				if name == "placeholder" { field.placeholderText = string } else { field.placeholderColor = string.flatMap(Self.color) }
			case "type": Self.setSecure(field, string == "password")
			case "bezel": (field as? NodeTextField)?.styled = value.raw != nil && !value.isOn
			case "padding": Self.setPadding(field, Self.insets(value))
			case "size", "weight": Self.setFont(field, name, value)
			case "color": field.textColor = string.flatMap(Self.color) ?? .controlTextColor
			case "textAlign": field.alignment = Self.textAlignment(string)
			default: break
			}
		case let label as NSTextField:
			switch name {
			case "size", "weight": Self.setFont(label, name, value)
			case "padding": Self.setPadding(label, Self.insets(value))
			case "lines":
				label.maximumNumberOfLines = max(0, Int(value.number ?? 0))
				label.cell?.truncatesLastVisibleLine = label.maximumNumberOfLines > 0
			case "textAlign": label.alignment = Self.textAlignment(string)
			case "color": label.textColor = string.flatMap(Self.color) ?? .labelColor
			default: break
			}
		default: break
		}
	}

	/// A scroll scrolls along its stack's axis: `direction="row"` makes it a horizontal scroll, whose
	/// document is as tall as the clip view and as wide as its content.
	private func setScrollAxis(_ id: Int, _ scroll: NSScrollView, horizontal: Bool) {
		guard let column = scroll.documentView else { return }
		let clip = scroll.contentView
		scrollExtents[id]?.isActive = false
		let extent = horizontal
			? column.heightAnchor.constraint(equalTo: clip.heightAnchor)
			: column.widthAnchor.constraint(equalTo: clip.widthAnchor)
		extent.isActive = true
		scrollExtents[id] = extent
		scroll.hasVerticalScroller = !horizontal
		scroll.hasHorizontalScroller = horizontal
	}

	/// Loads `src` into the image box, then fires `load` (with the natural size, in pixels) or `error`.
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
			if let data, let image = NSImage(data: data), let pixels = image.representations.first {
				box.image = image
				box.state = "loaded \(pixels.pixelsWide)×\(pixels.pixelsHigh)"
				onEvent?(id, "load", ["naturalWidth": pixels.pixelsWide, "naturalHeight": pixels.pixelsHigh])
			} else {
				box.state = "failed"
				onEvent?(id, "error", [:])
			}
		}
	}

	private func setSize(_ id: Int, _ view: NSView, _ name: String, _ value: Double?) {
		var constraints = sizeConstraints[id] ?? [:]
		constraints[name]?.isActive = false
		constraints[name] = nil
		if let value {
			let anchor = name == "width" ? view.widthAnchor : view.heightAnchor
			let constraint = anchor.constraint(equalToConstant: value)
			constraint.isActive = true
			constraints[name] = constraint
		}
		sizeConstraints[id] = constraints
	}

	private func idOf(_ view: NSView) -> Int? {
		ids[ObjectIdentifier(view)]
	}

	// MARK: - Events

	@objc private func buttonClicked(_ sender: NodeButton) {
		onEvent?(sender.nodeId, "click", [:])
	}

	/// Continuous while dragging: snaps to `step`, then fires `input` when the value changed.
	@objc private func sliderMoved(_ sender: NodeSlider) {
		let value = sender.snap(sender.doubleValue)
		sender.doubleValue = value
		sender.wanted = value
		guard value != sender.lastSent else { return }
		sender.lastSent = value
		onEvent?(sender.nodeId, "input", ["value": value])
	}

	@objc private func selectChanged(_ sender: NodeSelect) {
		guard let title = sender.titleOfSelectedItem else { return }
		sender.wanted = title
		onEvent?(sender.nodeId, "change", ["value": title])
	}

	/// A JSON array of strings (how the renderer sends a select's `options`).
	static func stringArray(_ json: String?) -> [String] {
		guard let data = json?.data(using: .utf8),
			  let array = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return [] }
		return array.map { "\($0)" }
	}

	@objc private func toggleChanged(_ sender: NodeSwitch) {
		onEvent?(sender.nodeId, "change", ["checked": sender.state == .on])
	}

	/// `type="password"`: swaps the field's cell for a secure one (bullets, no copying out), and
	/// back. Swapping the cell rather than the view keeps the view's place and constraints.
	static func setSecure(_ field: NSTextField, _ secure: Bool) {
		guard let old = field.cell as? NSTextFieldCell, (old is NSSecureTextFieldCell) != secure else { return }
		let cell = secure ? PaddedSecureCell(textCell: old.stringValue) : PaddedCell(textCell: old.stringValue)
		if let padded = old as? Padded { (cell as? Padded)?.padding = padded.padding }
		cell.textColor = old.textColor
		cell.alignment = old.alignment
		cell.isEditable = old.isEditable
		cell.isSelectable = old.isSelectable
		cell.isBezeled = old.isBezeled
		cell.bezelStyle = old.bezelStyle
		cell.drawsBackground = old.drawsBackground
		cell.backgroundColor = old.backgroundColor
		cell.isScrollable = true
		cell.wraps = false
		cell.usesSingleLineMode = true
		cell.font = old.font
		cell.placeholderString = old.placeholderString
		if let colored = old.placeholderAttributedString { cell.placeholderAttributedString = colored }
		cell.target = old.target
		cell.action = old.action
		cell.sendsActionOnEndEditing = old.sendsActionOnEndEditing
		field.cell = cell
		field.needsDisplay = true
	}

	@objc private func inputSubmitted(_ sender: NodeTextField) {
		onEvent?(sender.nodeId, "submit", ["value": sender.stringValue])
	}

	func controlTextDidChange(_ notification: Notification) {
		guard let field = notification.object as? NodeTextField else { return }
		onEvent?(field.nodeId, "input", ["value": field.stringValue])
	}

	// MARK: - Values

	/// A color attribute. `light-dark(…)` becomes a dynamic color: it follows the view's appearance.
	static func color(_ value: String) -> NSColor? {
		let (light, dark) = splitLightDark(value)
		guard light != dark else { return plainColor(light) }
		guard let light = plainColor(light), let dark = plainColor(dark) else { return nil }
		return NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
	}

	private static func plainColor(_ value: String) -> NSColor? {
		switch value {
		case "secondary": return .secondaryLabelColor
		case "accent": return .controlAccentColor
		case "label": return .labelColor
		default: break
		}
		guard let c = parseHexColor(value) else { return nil }
		return NSColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: c.alpha)
	}

	/// `padding`: one number, or "top right bottom left".
	static func insets(_ value: AttributeValue) -> NSEdgeInsets {
		if let p = value.number { return NSEdgeInsets(top: p, left: p, bottom: p, right: p) }
		let sides = (value.string ?? "").split(separator: " ").compactMap { Double($0) }
		guard sides.count == 4 else { return NSEdgeInsets() }
		return NSEdgeInsets(top: sides[0], left: sides[3], bottom: sides[2], right: sides[1])
	}

	static func setPadding(_ field: NSTextField, _ padding: NSEdgeInsets) {
		(field.cell as? Padded)?.padding = padding
		field.invalidateIntrinsicContentSize()
		field.needsDisplay = true
	}

	static func setFont(_ field: NSTextField, _ name: String, _ value: AttributeValue) {
		let size = name == "size" ? (value.number ?? NSFont.systemFontSize) : field.font?.pointSize ?? NSFont.systemFontSize
		let weight = name == "weight" ? weight(value.string) : (field.font.map(weight(of:)) ?? .regular)
		field.font = .systemFont(ofSize: size, weight: weight)
	}

	static func textAlignment(_ value: String?) -> NSTextAlignment {
		switch value {
		case "center": return .center
		case "end": return .right
		default: return .natural
		}
	}

	static func weight(_ value: String?) -> NSFont.Weight {
		switch value {
		case "medium": return .medium
		case "semibold": return .semibold
		case "bold": return .bold
		default: return .regular
		}
	}

	static func weight(of font: NSFont) -> NSFont.Weight {
		let traits = font.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
		return NSFont.Weight((traits?[.weight] as? NSNumber)?.doubleValue ?? 0)
	}

	static func alignment(_ value: String?, horizontal: Bool) -> NSLayoutConstraint.Attribute {
		switch (value, horizontal) {
		case ("start", false): return .leading
		case ("center", false): return .centerX
		case ("end", false): return .trailing
		case ("start", true): return .top
		case ("center", true): return .centerY
		case ("end", true): return .bottom
		case (_, true): return .centerY
		default: return .leading
		}
	}

	// MARK: - Debug

	/// The app's views, then each open `overlay` (they hang on the window's content, not under the root).
	func describe() -> String {
		describe(views[0]!, depth: 0) + overlayIds.sorted().compactMap { views[$0] }.map { describe($0, depth: 0) }.joined()
	}

	private func describe(_ view: NSView, depth: Int) -> String {
		let id = idOf(view)
		let kind = id.flatMap { kinds[$0] } ?? "?"
		let f = view.frame
		var line = String(repeating: "  ", count: depth) + "<\(kind)> [\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))×\(Int(f.height))]"
		switch view {
		case let slider as NSSlider: line += " value \(formatSliderValue(slider.doubleValue))"
		case let select as NodeSelect: line += " \"\(select.titleOfSelectedItem ?? "")\""
		case let area as NodeTextArea: line += " \"\(area.textView.string)\""
		case let toggle as NSSwitch: line += toggle.state == .on ? " checked" : " unchecked"
		case let box as ImageBox: line += " \(box.state)"
		case let button as NSButton: line += " \"\(button.title)\""
		case let field as NSTextField where field.cell is NSSecureTextFieldCell:
			line += " \"\(String(repeating: "•", count: field.stringValue.count))\" password"
		case let field as NSTextField: line += " \"\(field.stringValue)\""
		default: break
		}
		if let view = view as? PaintedView {
			line += view.paint.description(in: view.effectiveAppearance, hovered: view.isHovered)
		}
		if let scroll = view as? NSScrollView, let column = scroll.documentView {
			line += " content \(Int(column.frame.height)) at \(Int(scroll.contentView.bounds.minY))"
		}
		var out = line + "\n"
		if let stack = (view as? NSStackView) ?? (view as? NSScrollView)?.documentView as? NSStackView {
			for child in stack.arrangedSubviews { out += describe(child, depth: depth + 1) }
		}
		return out
	}
}

/// `img`: draws its image as the layer's contents, scaled per `fit`; its natural size is the
/// image's, until `width`/`height` say otherwise.
final class ImageBox: NSView, PaintedView {
	let paint = Paint()
	var src: String?
	/// For describe(): empty, loading, loaded W×H, failed.
	var state = "empty"
	var image: NSImage? {
		didSet {
			invalidateIntrinsicContentSize()
			needsDisplay = true
		}
	}
	var fit = "contain" { didSet { needsDisplay = true } }
	/// `tint`: the image's opaque pixels are drawn in this color (an icon: white on transparent).
	var tint: NSColor? { didSet { needsDisplay = true } }

	init() {
		super.init(frame: .zero)
		wantsLayer = true
		layer?.masksToBounds = true
	}

	required init?(coder: NSCoder) { fatalError("not used") }

	override func layout() {
		super.layout()
		repaint()
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		repaint()
		if tint != nil { needsDisplay = true } // a dynamic tint resolves again
	}

	override var wantsUpdateLayer: Bool { true }

	/// The image with its pixels' color replaced by `color` (in the current appearance).
	private func tinted(_ image: NSImage, _ color: NSColor) -> NSImage {
		var resolved = color
		effectiveAppearance.performAsCurrentDrawingAppearance { resolved = color.usingColorSpace(.sRGB) ?? color }
		return NSImage(size: image.size, flipped: false) { rect in
			image.draw(in: rect)
			resolved.set()
			rect.fill(using: .sourceIn)
			return true
		}
	}

	override func updateLayer() {
		layer?.contents = image.map { image in tint.map { tinted(image, $0) } ?? image }
		layer?.contentsGravity = switch fit {
		case "cover": .resizeAspectFill
		case "fill": .resize
		default: .resizeAspect
		}
	}

	override var intrinsicContentSize: NSSize {
		image?.size ?? NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
	}
}

final class NodeSlider: NSSlider {
	var nodeId = 0
	var step = 0.0
	/// The value JS asked for, re-applied when min/max change (NSSlider clamps on set).
	var wanted = 0.0
	var lastSent: Double?
	/// The end of an interaction: a drag (mouse up) or a keyboard change.
	var onRelease: (() -> Void)?

	func snap(_ value: Double) -> Double {
		guard step > 0 else { return value }
		return min(maxValue, max(minValue, minValue + ((value - minValue) / step).rounded() * step))
	}

	override func mouseDown(with event: NSEvent) {
		super.mouseDown(with: event) // tracks the drag; returns when the mouse is released
		onRelease?()
	}

	override func keyDown(with event: NSEvent) {
		super.keyDown(with: event)
		onRelease?()
	}
}

/// `scroll`: an NSScrollView that, with `stick="end"`, starts at the end of its content and stays
/// there as the content grows, unless the user scrolled away from the end (a chat log).
final class NodeScroll: NSScrollView, PaintedView {
	let paint = Paint()
	var stickToEnd = false { didSet { if stickToEnd { scrollToEnd() } } }
	private var lastLength: CGFloat = 0
	private var observer: NSObjectProtocol?

	/// A natural size of zero, so `grow` (which lowers hugging) can stretch it like any other view; with
	/// none, a row stretched the button next to a growing scroll instead.
	override var intrinsicContentSize: NSSize { .zero }

	func track(_ document: NSView) {
		document.postsFrameChangedNotifications = true
		observer = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: document, queue: .main) { [weak self] _ in
			self?.contentChanged()
		}
	}

	deinit { observer.map(NotificationCenter.default.removeObserver) }

	override func layout() {
		super.layout()
		repaint()
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		repaint()
	}

	private func contentChanged() {
		guard let document = documentView else { return }
		let length = document.frame.height
		defer { lastLength = length }
		guard stickToEnd, length != lastLength else { return }
		// At the end before the change (or never scrolled yet): follow the content.
		if lastLength == 0 || contentView.bounds.maxY >= lastLength - 1 { scrollToEnd() }
	}

	func scrollToEnd() {
		guard let document = documentView else { return }
		contentView.scroll(to: NSPoint(x: contentView.bounds.minX, y: max(0, document.frame.height - contentView.bounds.height)))
		reflectScrolledClipView(contentView)
	}
}

/// `select`: a pop-up button over the options; `wanted` is the value JS asked for (or the user picked).
final class NodeSelect: NSPopUpButton {
	var nodeId = 0
	var options: [String] = []
	var wanted: String?

	init() {
		super.init(frame: .zero, pullsDown: false)
	}

	required init?(coder: NSCoder) { fatalError("not used") }

	/// Rebuilds the menu and selects `wanted` (the first option when it isn't one).
	func sync() {
		removeAllItems()
		addItems(withTitles: options)
		if let wanted, options.contains(wanted) { selectItem(withTitle: wanted) }
		else if !options.isEmpty { selectItem(at: 0) }
	}
}

/// `textarea`: several lines of editable text (NSScrollView over an NSTextView). `rows` is the height
/// in lines (it scrolls past that); Return adds a line. `input` fires on each edit by the user.
final class NodeTextArea: NSScrollView, NSTextViewDelegate {
	let textView = NSTextView()
	let placeholder = NSTextField(labelWithString: "")
	var rows = 3 { didSet { invalidateIntrinsicContentSize() } }
	/// Drawn by the box around it: no border, no background of its own.
	var styled = false {
		didSet {
			borderType = styled ? .noBorder : .bezelBorder
			drawsBackground = !styled
			textView.drawsBackground = !styled
		}
	}
	/// `enterkeyhint="send"`: Return fires `submit`, Shift+Return adds a line.
	var returnSends = false
	var onSubmit: ((String) -> Void)?
	private let onInput: (String) -> Void
	private var fromJS = false

	init(onInput: @escaping (String) -> Void) {
		self.onInput = onInput
		super.init(frame: .zero)
		hasVerticalScroller = true
		borderType = .bezelBorder
		drawsBackground = true
		textView.isRichText = false
		textView.allowsUndo = true
		textView.font = .systemFont(ofSize: 13)
		textView.isVerticallyResizable = true
		textView.isHorizontallyResizable = false
		textView.autoresizingMask = [.width]
		textView.textContainer?.widthTracksTextView = true
		textView.textContainerInset = NSSize(width: 4, height: 6)
		textView.delegate = self
		documentView = textView
		placeholder.textColor = .placeholderTextColor
		placeholder.translatesAutoresizingMaskIntoConstraints = false
		textView.addSubview(placeholder)
		NSLayoutConstraint.activate([
			placeholder.leadingAnchor.constraint(equalTo: textView.leadingAnchor, constant: 9),
			placeholder.topAnchor.constraint(equalTo: textView.topAnchor, constant: 6),
		])
	}

	required init?(coder: NSCoder) { fatalError("not used") }

	override var intrinsicContentSize: NSSize {
		let line = textView.layoutManager?.defaultLineHeight(for: textView.font ?? .systemFont(ofSize: 13)) ?? 16
		return NSSize(width: NSView.noIntrinsicMetric, height: ceil(line) * CGFloat(rows) + 12)
	}

	func setFromJS(_ text: String) {
		guard textView.string != text else { return }
		fromJS = true
		textView.string = text
		fromJS = false
		placeholder.isHidden = !text.isEmpty
	}

	func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
		guard returnSends, selector == #selector(NSResponder.insertNewline(_:)),
			  NSApp.currentEvent?.modifierFlags.contains(.shift) != true else { return false }
		onSubmit?(textView.string)
		return true
	}

	func textDidChange(_ notification: Notification) {
		placeholder.isHidden = !textView.string.isEmpty
		if !fromJS { onInput(textView.string) }
	}
}

final class NodeSwitch: NSSwitch {
	var nodeId = 0
}
#endif
