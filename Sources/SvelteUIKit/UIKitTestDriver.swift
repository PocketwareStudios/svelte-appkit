#if os(iOS)
import SvelteNativeCore
import UIKit

/// Drives the real UIKit controls for the shared self-test (js/src/selftest.ts).
final class UIKitTestDriver: SelfTestDriver {
	private let window: UIWindow
	private let tree: UIKitTree

	init(window: UIWindow, tree: UIKitTree) {
		self.window = window
		self.tree = tree
	}

	private func controls<T: UIView>(_ type: T.Type, in view: UIView? = nil) -> [T] {
		let view = view ?? window
		return view.subviews.flatMap { ($0 as? T).map { [$0] } ?? [] + controls(type, in: $0) }
	}

	/// Every box, nested ones too (`controls` stops at the first match in each branch, and boxes hold boxes).
	private func boxes(in view: UIView? = nil) -> [BoxView] {
		let view = view ?? window
		return view.subviews.flatMap { ($0 as? BoxView).map { [$0] } ?? [] } + view.subviews.flatMap { boxes(in: $0) }
	}

	private var placeholder = ""
	private var field: NodeField? {
		controls(NodeField.self).first { placeholder.isEmpty || $0.placeholderText == placeholder }
	}

	/// A `textarea` stands in when no single-line input matches (typed into by `type`; it has no Return).
	private var area: NodeTextArea? {
		controls(NodeTextArea.self).first { placeholder.isEmpty || $0.placeholderLabel.text == placeholder }
	}

	func focus(_ placeholder: String) -> Bool {
		self.placeholder = placeholder
		return field != nil || area != nil
	}

	/// A button titled `title`, or a box with an `onclick` that holds a label with that text (or an icon with that `alt`).
	func click(_ title: String) -> Bool {
		if let button = controls(NodeButton.self).first(where: { $0.label == title }) {
			button.sendActions(for: .primaryActionTriggered)
			return true
		}
		let box = boxes().first { box in
			box.tap != nil && (controls(UILabel.self, in: box).contains { $0.text == title }
				|| controls(ImageBox.self, in: box).contains { $0.accessibilityLabel == title })
		}
		guard let tap = box?.tap else { return false }
		tap.trigger()
		return true
	}

	func type(_ text: String) -> Bool {
		if field == nil, let area {
			area.text = text
			area.textViewDidChange(area)
			return true
		}
		guard let field else { return false }
		field.text = text
		field.sendActions(for: .editingChanged)
		return true
	}

	func submit() -> Bool {
		if field == nil, area != nil { return false } // a textarea has no Return: click its button
		guard let field else { return false }
		field.sendActions(for: .primaryActionTriggered)
		return true
	}

	func inputValue() -> String? { field?.text ?? area?.text }

	func describeTree() -> String { tree.describe() }

	func isFullyVisible(_ text: String) -> Bool {
		controls(UILabel.self).contains { label in
			guard label.text?.contains(text) == true, !label.isHidden else { return false }
			let rect = label.convert(label.bounds, to: window).insetBy(dx: 1, dy: 1)
			guard window.bounds.contains(rect) else { return false }
			// Clipped by a scroll view on the way up?
			var ancestor = label.superview
			while let view = ancestor {
				if let scroll = view as? UIScrollView, !scroll.convert(scroll.bounds, to: window).contains(rect) {
					return false
				}
				ancestor = view.superview
			}
			return true
		}
	}

	private var scrollView: ScrollBox? { controls(ScrollBox.self).first }

	func scrollMetrics() -> (visible: Double, content: Double)? {
		guard let scroll = scrollView else { return nil }
		return (Double(scroll.bounds.height), Double(scroll.contentSize.height))
	}

	func scrollToEnd() -> Bool {
		guard let scroll = scrollView else { return false }
		let end = scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
		scroll.setContentOffset(CGPoint(x: 0, y: max(-scroll.adjustedContentInset.top, end)), animated: false)
		return true
	}

	func scrollRowToEnd() -> Bool {
		guard let scroll = controls(ScrollBox.self).first(where: { $0.alwaysBounceHorizontal }) else { return false }
		let end = scroll.contentSize.width - scroll.bounds.width + scroll.adjustedContentInset.right
		scroll.setContentOffset(CGPoint(x: max(-scroll.adjustedContentInset.left, end), y: 0), animated: false)
		return true
	}

	func flipToggle() -> Bool {
		guard let toggle = controls(UISwitch.self).first else { return false }
		toggle.setOn(!toggle.isOn, animated: false)
		toggle.sendActions(for: .valueChanged)
		return true
	}

	func slide(to value: Double?, release: Bool) -> Bool {
		guard let slider = controls(NodeSlider.self).first else { return false }
		if let value {
			slider.value = Float(value)
			slider.sendActions(for: .valueChanged) // what each drag step does
		}
		if release { slider.sendActions(for: .touchUpInside) } // lifting the finger
		return true
	}

	func pick(_ option: String) -> Bool {
		guard let select = controls(NodeSelect.self).first(where: { $0.options.contains(option) }) else { return false }
		select.choose(option)
		return true
	}

	func setAppearance(_ name: String) -> Bool {
		window.overrideUserInterfaceStyle = name == "dark" ? .dark : name == "light" ? .light : .unspecified
		return true
	}

	func hover(_ title: String) -> Bool {
		let buttons = controls(NodeButton.self)
		for button in buttons { button.isHighlighted = button.label == title }
		return title.isEmpty || buttons.contains { $0.label == title }
	}

	func snapshot(to url: URL) {
		let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
			window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
		}
		try? image.pngData()?.write(to: url)
	}
}
#endif
