#if os(macOS)
import AppKit
import SvelteNativeCore

/// `--self-test <dir>` on macOS: drives the real AppKit controls for the shared self-test (js/src/selftest.ts).
final class AppKitTestDriver: SelfTestDriver {
	private let window: NSWindow
	private let tree: AppKitTree

	init(window: NSWindow, tree: AppKitTree) {
		self.window = window
		self.tree = tree
	}

	private func controls<T: NSView>(_ type: T.Type, in view: NSView? = nil) -> [T] {
		let view = view ?? window.contentView!
		return view.subviews.flatMap { ($0 as? T).map { [$0] } ?? [] + controls(type, in: $0) }
	}

	/// Every box, nested ones too (`controls` stops at the first match in each branch, and boxes hold boxes).
	private func boxes(in view: NSView? = nil) -> [BoxView] {
		(view ?? window.contentView!).subviews.flatMap { ($0 as? BoxView).map { [$0] } ?? [] } + (view ?? window.contentView!).subviews.flatMap { boxes(in: $0) }
	}

	private var placeholder = ""
	private var field: NSTextField? {
		// Not placeholderString: it's empty once the placeholder has a color.
		controls(NodeTextField.self).first { $0.isEditable && (placeholder.isEmpty || $0.placeholderText == placeholder) }
	}

	/// A `textarea` stands in when no single-line input matches (typed into by `type`; it has no Return).
	private var area: NodeTextArea? {
		controls(NodeTextArea.self).first { placeholder.isEmpty || $0.placeholder.stringValue == placeholder }
	}

	func focus(_ placeholder: String) -> Bool {
		self.placeholder = placeholder
		return field != nil || area != nil
	}

	/// A button titled `title`, or a box with an `onclick` that holds a label with that text (or an icon with that `alt`).
	func click(_ title: String) -> Bool {
		if let button = controls(NSButton.self).first(where: { $0.title == title }) {
			button.performClick(nil)
			return true
		}
		let box = boxes().first { box in
			box.onClick != nil && (controls(NSTextField.self, in: box).contains { $0.stringValue == title }
				|| controls(ImageBox.self, in: box).contains { $0.accessibilityLabel() == title })
		}
		guard let onClick = box?.onClick else { return false }
		onClick()
		return true
	}

	func type(_ text: String) -> Bool {
		if field == nil, let area {
			area.textView.string = text
			area.textDidChange(Notification(name: NSText.didChangeNotification, object: area.textView))
			return true
		}
		guard let field else { return false }
		field.stringValue = text
		field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
		return true
	}

	func submit() -> Bool {
		if field == nil, let area { // Return only submits with enterkeyhint="send"
			guard area.returnSends else { return false }
			return area.textView(area.textView, doCommandBy: #selector(NSResponder.insertNewline(_:)))
		}
		guard let field else { return false }
		return field.sendAction(field.action, to: field.target)
	}

	func inputValue() -> String? { field?.stringValue ?? area?.textView.string }

	func describeTree() -> String { tree.describe() }

	func isFullyVisible(_ text: String) -> Bool {
		guard let content = window.contentView else { return false }
		return controls(NSTextField.self).contains { label in
			guard !label.isEditable, label.stringValue.contains(text), !label.isHiddenOrHasHiddenAncestor else { return false }
			// The alignment rect: a label's frame reaches 2 pt past its text on each side, past a
			// scroll's edge when it fills the scroll.
			guard let parent = label.superview else { return false }
			let rect = parent.convert(label.alignmentRect(forFrame: label.frame), to: nil).insetBy(dx: 1, dy: 1)
			guard content.convert(content.bounds, to: nil).contains(rect) else { return false }
			// Clipped by a scroll view on the way up?
			var ancestor = label.superview
			while let view = ancestor {
				if let clip = view as? NSClipView, !clip.convert(clip.bounds, to: nil).contains(rect) { return false }
				ancestor = view.superview
			}
			return true
		}
	}

	/// The first scroll view that isn't a textarea's own.
	private var scrollView: NSScrollView? { controls(NSScrollView.self).first { !($0.documentView is NSTextView) } }

	func scrollMetrics() -> (visible: Double, content: Double)? {
		guard let scroll = scrollView, let column = scroll.documentView else { return nil }
		return (Double(scroll.contentView.bounds.height), Double(column.frame.height))
	}

	func scrollToEnd() -> Bool {
		guard let scroll = scrollView, let column = scroll.documentView else { return false }
		let clip = scroll.contentView
		// The column is flipped (y grows downward): its end is at height - visible height.
		clip.scroll(to: NSPoint(x: 0, y: max(0, column.frame.height - clip.bounds.height)))
		scroll.reflectScrolledClipView(clip)
		return true
	}

	func scrollRowToEnd() -> Bool {
		guard let scroll = controls(NSScrollView.self).first(where: { $0.hasHorizontalScroller }),
			  let row = scroll.documentView else { return false }
		let clip = scroll.contentView
		clip.scroll(to: NSPoint(x: max(0, row.frame.width - clip.bounds.width), y: 0))
		scroll.reflectScrolledClipView(clip)
		return true
	}

	func flipToggle() -> Bool {
		guard let toggle = controls(NSSwitch.self).first else { return false }
		toggle.state = toggle.state == .on ? .off : .on
		return toggle.sendAction(toggle.action, to: toggle.target)
	}

	func slide(to value: Double?, release: Bool) -> Bool {
		guard let slider = controls(NodeSlider.self).first else { return false }
		if let value {
			slider.doubleValue = value
			_ = slider.sendAction(slider.action, to: slider.target) // what each drag step does
		}
		if release { slider.onRelease?() } // what mouseDown does once the drag ends
		return true
	}

	func pick(_ option: String) -> Bool {
		guard let select = controls(NodeSelect.self).first(where: { $0.item(withTitle: option) != nil }) else { return false }
		select.selectItem(withTitle: option)
		return select.sendAction(select.action, to: select.target)
	}

	func setAppearance(_ name: String) -> Bool {
		window.appearance = name == "auto" ? nil : NSAppearance(named: name == "dark" ? .darkAqua : .aqua)
		return true
	}

	func hover(_ title: String) -> Bool {
		let buttons = controls(NodeButton.self)
		for button in buttons { button.hovered = button.title == title }
		return title.isEmpty || buttons.contains { $0.title == title }
	}

	func snapshot(to url: URL) {
		guard let view = window.contentView,
			  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
		view.cacheDisplay(in: view.bounds, to: rep)
		try? rep.representation(using: .png, properties: [:])?.write(to: url)
	}
}
#endif
