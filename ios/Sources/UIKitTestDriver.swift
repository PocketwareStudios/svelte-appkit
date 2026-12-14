import SvelteNativeCore
import UIKit

/// Drives the real UIKit controls for the shared SelfTestScript (core).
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

	private var field: UITextField? { controls(UITextField.self).first }

	func click(_ title: String) -> Bool {
		guard let button = controls(UIButton.self).first(where: { $0.configuration?.title == title }) else {
			return false
		}
		button.sendActions(for: .primaryActionTriggered)
		return true
	}

	func type(_ text: String) -> Bool {
		guard let field else { return false }
		field.text = text
		field.sendActions(for: .editingChanged)
		return true
	}

	func submit() -> Bool {
		guard let field else { return false }
		field.sendActions(for: .primaryActionTriggered)
		return true
	}

	func inputValue() -> String? { field?.text }

	func describeTree() -> String { tree.describe() }

	func snapshot(to url: URL) {
		let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
			window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
		}
		try? image.pngData()?.write(to: url)
	}
}
