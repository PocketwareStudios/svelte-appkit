import AppKit
import SvelteNativeCore

/// `--self-test <dir>` on macOS: drives the real AppKit controls for SelfTestScript (core).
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

	private var field: NSTextField? { controls(NSTextField.self).first { $0.isEditable } }

	func click(_ title: String) -> Bool {
		guard let button = controls(NSButton.self).first(where: { $0.title == title }) else { return false }
		button.performClick(nil)
		return true
	}

	func type(_ text: String) -> Bool {
		guard let field else { return false }
		field.stringValue = text
		field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
		return true
	}

	func submit() -> Bool {
		guard let field else { return false }
		return field.sendAction(field.action, to: field.target)
	}

	func inputValue() -> String? { field?.stringValue }

	func describeTree() -> String { tree.describe() }

	func snapshot(to url: URL) {
		guard let view = window.contentView,
			  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
		view.cacheDisplay(in: view.bounds, to: rep)
		try? rep.representation(using: .png, properties: [:])?.write(to: url)
	}
}
