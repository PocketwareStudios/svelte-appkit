import AppKit

/// `--self-test <dir>`: drives the demo through real native controls (performClick, typed text),
/// then writes a PNG and the view tree after each step, and quits. The exit code is 0 when every
/// check passed.
final class SelfTest {
	private let window: NSWindow
	private let tree: NativeTree
	private let dir: URL
	private var failures: [String] = []
	private var log = ""

	init(window: NSWindow, tree: NativeTree, dir: URL) {
		self.window = window
		self.tree = tree
		self.dir = dir
	}

	func run() {
		try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		let steps: [(String, () -> Void)] = [
			("1-initial", {}),
			("2-plus-twice", { [self] in click("+"); click("+") }),
			("3-two-todos", { [self] in
				type("Buy milk"); click("Add")
				type("Call the choir"); submit()
			}),
			("4-removed-first", { [self] in click("Remove") }),
			("5-minus-three", { [self] in click("−"); click("−"); click("−") })
		]
		var delay = 0.4
		for (name, action) in steps {
			DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [self] in
				action()
				// Let the microtask flush and AppKit layout run before capturing.
				DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [self] in capture(name) }
			}
			delay += 0.4
		}
		DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.2) { [self] in finish() }
	}

	// MARK: - Actions through the real controls

	private func controls<T: NSView>(_ type: T.Type, in view: NSView? = nil) -> [T] {
		let view = view ?? window.contentView!
		return view.subviews.flatMap { ($0 as? T).map { [$0] } ?? [] + controls(type, in: $0) }
	}

	private func click(_ title: String) {
		guard let button = controls(NSButton.self).first(where: { $0.title == title }) else {
			return fail("no button \"\(title)\"")
		}
		button.performClick(nil)
	}

	private func field() -> NSTextField? {
		controls(NSTextField.self).first { $0.isEditable }
	}

	private func type(_ text: String) {
		guard let field = field() else { return fail("no input") }
		field.stringValue = text
		field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
	}

	private func submit() {
		guard let field = field() else { return fail("no input") }
		field.sendAction(field.action, to: field.target)
	}

	// MARK: - Checks and output

	private func capture(_ name: String) {
		let text = tree.describe()
		log += "── \(name)\n\(text)"
		check(name, text)
		guard let view = window.contentView,
			  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
		view.cacheDisplay(in: view.bounds, to: rep)
		try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(name).png"))
	}

	private func check(_ step: String, _ tree: String) {
		func expect(_ fragment: String) {
			if !tree.contains(fragment) { fail("\(step): missing \(fragment)") }
		}
		func absent(_ fragment: String) {
			if tree.contains(fragment) { fail("\(step): unexpected \(fragment)") }
		}
		switch step {
		case "1-initial":
			expect("\"Count: 0\""); expect("\"Nothing to do.\""); absent("Positive")
		case "2-plus-twice":
			expect("\"Count: 2\""); expect("\"Positive\"")
		case "3-two-todos":
			expect("\"Buy milk\""); expect("\"Call the choir\""); absent("Nothing to do.")
			expect("\"2 to-do(s)")
			if field()?.stringValue != "" { fail("\(step): input not cleared") }
		case "4-removed-first":
			absent("\"Buy milk\""); expect("\"Call the choir\""); expect("\"1 to-do(s)")
		case "5-minus-three":
			expect("\"Count: -1\""); expect("\"Negative\"")
		default: break
		}
	}

	private func fail(_ message: String) {
		failures.append(message)
	}

	private func finish() {
		log += failures.isEmpty ? "\nPASS\n" : "\nFAIL\n" + failures.map { "- \($0)" }.joined(separator: "\n") + "\n"
		try? log.write(to: dir.appendingPathComponent("tree.txt"), atomically: true, encoding: .utf8)
		print(log)
		exit(failures.isEmpty ? 0 : 1)
	}
}
