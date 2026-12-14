import AppKit

/// The native side of the renderer: one AppKit view per node id, updated from the batches of
/// operations sent by js/src/renderer.ts (`create`, `attr`, `text`, `children`, `release`).
///
/// Elements:
/// - `root`: the window's content (id 0), a vertical stack
/// - `box`: NSStackView — direction, gap, padding, align, grow, width, height, background, radius
/// - `text`: label — size, weight, color, grow
/// - `button`: NSButton — disabled, grow; fires `click`
/// - `input`: NSTextField — value, placeholder, grow, width; fires `input` and `submit`
/// - `label`: bare text inside a box
final class NativeTree: NSObject, NSTextFieldDelegate {
	private(set) var views: [Int: NSView] = [:]
	private var kinds: [Int: String] = [:]
	private var grows: Set<Int> = []
	private var sizeConstraints: [Int: [String: NSLayoutConstraint]] = [:]
	/// `align` of each box (nil: fill for columns, center for rows).
	private var crossAlign: [Int: String] = [:]
	/// The constraint making a child fill its stack's cross axis, by child id.
	private var fillConstraints: [Int: NSLayoutConstraint] = [:]
	private var ids: [ObjectIdentifier: Int] = [:]
	/// Set by main.swift once the JS runtime exists (events go back through it).
	var onEvent: ((Int, String, [String: Any]) -> Void)?

	init(root: NSStackView) {
		super.init()
		views[0] = root
		kinds[0] = "root"
		ids[ObjectIdentifier(root)] = 0
	}

	func apply(_ ops: [[Any]]) {
		for op in ops {
			guard let name = op.first as? String, op.count >= 2, let id = (op[1] as? NSNumber)?.intValue else { continue }
			switch name {
			case "create": create(id, kind: op[2] as? String ?? "box")
			case "attr": setAttribute(id, op[2] as? String ?? "", op.count > 3 ? op[3] : nil)
			case "text": setText(id, op[2] as? String ?? "")
			case "children": setChildren(id, (op[2] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.intValue })
			case "release": release(id)
			default: NSLog("unknown op \(name)")
			}
		}
	}

	// MARK: - Operations

	private func create(_ id: Int, kind: String) {
		let view: NSView
		switch kind {
		case "box":
			let stack = BoxView()
			stack.orientation = .vertical
			stack.spacing = 0
			view = stack
		case "text", "label":
			let label = NSTextField(wrappingLabelWithString: "")
			label.isSelectable = false
			view = label
		case "button":
			let button = NodeButton(title: "", target: self, action: #selector(buttonClicked(_:)))
			button.nodeId = id
			button.bezelStyle = .push
			view = button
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

	private func release(_ id: Int) {
		guard let view = views.removeValue(forKey: id) else { return }
		if let stack = view.superview as? NSStackView { stack.removeArrangedSubview(view) }
		view.removeFromSuperview()
		ids[ObjectIdentifier(view)] = nil
		kinds[id] = nil
		crossAlign[id] = nil
		fillConstraints[id] = nil
		grows.remove(id)
		sizeConstraints[id] = nil
	}

	private func setText(_ id: Int, _ text: String) {
		switch views[id] {
		case let button as NSButton: button.title = text
		case let field as NSTextField: field.stringValue = text
		default: break
		}
	}

	private func setChildren(_ id: Int, _ ids: [Int]) {
		guard let stack = views[id] as? NSStackView else { return }
		let wanted = ids.compactMap { views[$0] }
		if stack.arrangedSubviews != wanted {
			for view in stack.arrangedSubviews {
				stack.removeArrangedSubview(view)
				view.removeFromSuperview()
			}
			for view in wanted { stack.addArrangedSubview(view) }
		}
		// `grow`: lowest hugging along the stack's axis, so the element takes the free space.
		for childId in ids {
			guard let view = views[childId] else { continue }
			let axis: NSLayoutConstraint.Orientation = stack.orientation == .horizontal ? .horizontal : .vertical
			view.setContentHuggingPriority(grows.contains(childId) ? .init(1) : .init(250), for: axis)
		}
		layoutCrossAxis(id)
	}

	/// NSStackView has no "fill" alignment: children that fill the cross axis (the default in a
	/// column, `align="fill"` in a row) get a constraint to the stack's size, minus its padding.
	private func layoutCrossAxis(_ id: Int) {
		guard let stack = views[id] as? NSStackView else { return }
		let horizontal = stack.orientation == .horizontal
		let align = crossAlign[id]
		let fill = align == "fill" || (align == nil && !horizontal)
		stack.alignment = fill ? (horizontal ? .top : .leading) : Self.alignment(align, horizontal: horizontal)
		let insets = stack.edgeInsets
		for child in stack.arrangedSubviews {
			guard let childId = idOf(child) else { continue }
			fillConstraints.removeValue(forKey: childId)?.isActive = false
			guard fill else { continue }
			let constraint = horizontal
				? child.heightAnchor.constraint(equalTo: stack.heightAnchor, constant: -(insets.top + insets.bottom))
				: child.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -(insets.left + insets.right))
			constraint.priority = .init(999)
			constraint.isActive = true
			fillConstraints[childId] = constraint
		}
	}

	private func setAttribute(_ id: Int, _ name: String, _ raw: Any?) {
		guard let view = views[id] else { return }
		let value: Any? = raw is NSNull ? nil : raw
		let number = (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap(Double.init)
		let string = value.map { "\($0)" }

		switch name {
		case "grow":
			if value == nil || value as? Bool == false { grows.remove(id) } else { grows.insert(id) }
			if let parent = view.superview as? NSStackView, let parentId = idOf(parent) {
				setChildren(parentId, parent.arrangedSubviews.compactMap(idOf))
			}
			return
		case "width", "height":
			setSize(id, view, name, number)
			return
		case "background", "radius":
			view.wantsLayer = true
			if name == "background" { view.layer?.backgroundColor = string.flatMap(Self.color)?.cgColor }
			else { view.layer?.cornerRadius = number ?? 0 }
			return
		default: break
		}

		switch view {
		case let stack as NSStackView:
			switch name {
			case "direction":
				stack.orientation = string == "row" ? .horizontal : .vertical
				layoutCrossAxis(id)
			case "gap": stack.spacing = number ?? 0
			case "padding":
				let p = number ?? 0
				stack.edgeInsets = NSEdgeInsets(top: p, left: p, bottom: p, right: p)
				layoutCrossAxis(id)
			case "align":
				crossAlign[id] = string
				layoutCrossAxis(id)
			default: break
			}
		case let button as NSButton:
			if name == "disabled" { button.isEnabled = value == nil || value as? Bool == false }
		case let field as NSTextField where field.isEditable:
			switch name {
			case "value":
				let text = string ?? ""
				if field.stringValue != text { field.stringValue = text } // don't move the caret needlessly
			case "placeholder": field.placeholderString = string
			default: break
			}
		case let label as NSTextField:
			switch name {
			case "size", "weight":
				let size = name == "size" ? (number ?? NSFont.systemFontSize) : label.font?.pointSize ?? NSFont.systemFontSize
				let weight = name == "weight" ? Self.weight(string) : (label.font.map(Self.weight(of:)) ?? .regular)
				label.font = .systemFont(ofSize: size, weight: weight)
			case "color": label.textColor = string.flatMap(Self.color) ?? .labelColor
			default: break
			}
		default: break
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

	@objc private func inputSubmitted(_ sender: NodeTextField) {
		onEvent?(sender.nodeId, "submit", ["value": sender.stringValue])
	}

	func controlTextDidChange(_ notification: Notification) {
		guard let field = notification.object as? NodeTextField else { return }
		onEvent?(field.nodeId, "input", ["value": field.stringValue])
	}

	// MARK: - Values

	static func color(_ value: String) -> NSColor? {
		switch value {
		case "secondary": return .secondaryLabelColor
		case "accent": return .controlAccentColor
		case "label": return .labelColor
		default: break
		}
		var hex = value.trimmingCharacters(in: .whitespaces)
		guard hex.hasPrefix("#") else { return nil }
		hex.removeFirst()
		if hex.count == 3 || hex.count == 4 { hex = hex.map { "\($0)\($0)" }.joined() }
		guard hex.count == 6 || hex.count == 8, let rgba = UInt64(hex, radix: 16) else { return nil }
		let has_alpha = hex.count == 8
		let v = has_alpha ? rgba : rgba << 8 | 0xff
		return NSColor(
			srgbRed: CGFloat((v >> 24) & 0xff) / 255, green: CGFloat((v >> 16) & 0xff) / 255,
			blue: CGFloat((v >> 8) & 0xff) / 255, alpha: CGFloat(v & 0xff) / 255)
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

	/// The view tree as indented text (used by --self-test).
	func describe(_ view: NSView? = nil, depth: Int = 0) -> String {
		let view = view ?? views[0]!
		let id = idOf(view)
		let kind = id.flatMap { kinds[$0] } ?? "?"
		let f = view.frame
		var line = String(repeating: "  ", count: depth) + "<\(kind)> [\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))×\(Int(f.height))]"
		switch view {
		case let button as NSButton: line += " \"\(button.title)\""
		case let field as NSTextField: line += " \"\(field.stringValue)\""
		default: break
		}
		var out = line + "\n"
		if let stack = view as? NSStackView {
			for child in stack.arrangedSubviews { out += describe(child, depth: depth + 1) }
		}
		return out
	}
}

/// A stack whose coordinates start at the top, like a page.
final class BoxView: NSStackView {
	override var isFlipped: Bool { true }
}

final class NodeButton: NSButton {
	var nodeId = 0
}

final class NodeTextField: NSTextField {
	var nodeId = 0
}
